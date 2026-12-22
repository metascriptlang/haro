import {
	Accessor, createSignal, untrack,
} from "../../../../../../neon/src/core/signal";
import { onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	Pressable, View, ViewHandle,
} from "../../../../../../neon/src/components/primitives";
import { StyleSheet } from "../../../../../../neon/src/api/styleSheet";
import {
	AppCommand, AppCommandKind, Axis, ChromeCaption, ChromeIcon, ChromeText,
	FramePane, HaroSurface, HostPane, PaneId, CHROME_BORDER, CHROME_MUTED,
	CHROME_PANEL, CHROME_SELECTED, CHROME_STRONG, ICON_CLOSE, ICON_SPLIT_DOWN,
	ICON_SPLIT_RIGHT, ICON_UNZOOM, ICON_ZOOM,
} from "../../../../surface/surface";

const MENU_WIDTH: float64 = 228;
const SWAP_ARROWS = "↔";
const ZOOM_ROW: int32 = 2;

export struct PaneMenuTarget {
	at: HostPane;
	active: PaneId;
	x: number;
	y: number;
}

export type MenuContent =
	(target: PaneMenuTarget, stock: () => NeonNode) => NeonNode;

export struct TerminalMenuItem {
	label: string;
	icon: string;
	key: string;
	run: () => void;
}

export function terminalMenuItems(
	h: HaroSurface,
	at: HostPane,
	active: PaneId,
): TerminalMenuItem[] {
	const zoomed = h.frame().layout.zoomed;
	const row = (
		label: string,
		icon: string,
		key: string,
		command: AppCommand,
	): TerminalMenuItem =>
		({ label, icon, key, run: (): void => { h.run(command); } });
	const rows: TerminalMenuItem[] = [
		row("Split right", ICON_SPLIT_RIGHT, "", {
			kind: AppCommandKind.SplitPane, axis: Axis.SideBySide,
			before: false, pane: at,
		}),
		row("Split down", ICON_SPLIT_DOWN, "", {
			kind: AppCommandKind.SplitPane, axis: Axis.Stacked,
			before: false, pane: at,
		}),
		row(zoomed ? "Unzoom" : "Zoom", zoomed ? ICON_UNZOOM : ICON_ZOOM,
			"Ctrl+Enter", { kind: AppCommandKind.ZoomPane, pane: at }),
	];
	if (active != at.pane && active == h.frame().layout.focused) {
		rows.push(row("Swap with active pane", SWAP_ARROWS, "",
			{ kind: AppCommandKind.SwapPanes, pane: at, target: active }));
	}
	rows.push(row("Close pane", ICON_CLOSE, "",
		{ kind: AppCommandKind.ClosePane, pane: at }));
	return rows;
}

function choose(
	h: HaroSurface,
	at: HostPane,
	item: TerminalMenuItem,
	dismiss: () => void,
): void {
	const f = h.frame();
	const shown = f.host == at.host &&
		f.layout.panes.some((p: FramePane): boolean => p.id == at.pane);
	dismiss();
	if (shown) { item.run(); }
}

export function chooseMenuItem(
	h: HaroSurface,
	at: HostPane,
	item: TerminalMenuItem,
): void {
	choose(h, at, item, (): void => {
		h.run({ kind: AppCommandKind.DismissPaneMenu });
	});
}

export function TerminalMenuRow(props: {
	item: Accessor<TerminalMenuItem>;
	selected: Accessor<boolean>;
	hover: () => void;
	press: () => void;
}): NeonNode {
	return <Pressable style={{ height: 29, flexDirection: "row",
		alignItems: "center", paddingHorizontal: 8, gap: 8, borderRadius: 4,
		backgroundColor: props.selected() ? CHROME_SELECTED : "transparent" }}
		onHoverIn={(e: NeonEvent): void => { props.hover(); }}
		onPress={(e: NeonEvent): void => { props.press(); }}>
		<View style={{ width: 16, alignItems: "center" }}>
			<Show when={props.item().icon == SWAP_ARROWS} fallback={
				<ChromeIcon icon={props.item().icon} color={CHROME_MUTED} />}>
				<ChromeText text={SWAP_ARROWS} color={CHROME_MUTED} />
			</Show>
		</View>
		<View style={{ flexGrow: 1 }}>
			<ChromeText text={props.item().label} color={CHROME_STRONG} />
		</View>
		<Show when={props.item().key != ""}>
			<ChromeCaption text={props.item().key} color={CHROME_MUTED} />
		</Show>
	</Pressable>;
}

function MenuRows(props: {
	items: Accessor<TerminalMenuItem[]>;
	selected: Accessor<int32>;
	select: (row: int32) => void;
	choose: (item: TerminalMenuItem) => void;
}): NeonNode {
	return <For each={props.items()}
		keyed={(i: TerminalMenuItem): string => i.label}>
		{(item: Accessor<TerminalMenuItem>, index: Accessor<number>): NeonNode =>
			<TerminalMenuRow item={item()} selected={props.selected() == index()}
				hover={(): void => { props.select(index() as int32); }}
				press={(): void => { props.choose(item()); }} />}
	</For>;
}

export function TerminalMenuItems(props: {
	haro: HaroSurface;
	at: HostPane;
	active: PaneId;
}): NeonNode {
	const h = props.haro;
	const [selected, setSelected] = createSignal<int32>(-1);
	return <MenuRows items={terminalMenuItems(h, props.at, props.active)}
		selected={selected()}
		select={(row: int32): void => { setSelected(row); }}
		choose={(item: TerminalMenuItem): void => {
			chooseMenuItem(h, props.at, item);
		}} />;
}

export function PaneMenu(props: {
	haro: HaroSurface;
	menu: Accessor<PaneMenuTarget | null>;
	dismiss: () => void;
	custom?: Accessor<MenuContent | null>;
}): NeonNode {
	const targets = (): PaneMenuTarget[] => {
		const t = props.menu();
		return t === null ? [] : [t];
	};
	const targetKey = (t: PaneMenuTarget): string =>
		`${t.at.host as int32}:${t.at.pane as int32}`;
	return <For each={targets()} keyed={targetKey}>
		{(t: Accessor<PaneMenuTarget>): NeonNode => <OpenMenu haro={props.haro}
			target={t()} dismiss={props.dismiss}
			custom={props.custom?.() ?? null} />}
	</For>;
}

function OpenMenu(props: {
	haro: HaroSurface;
	target: PaneMenuTarget;
	dismiss: () => void;
	custom: Accessor<MenuContent | null>;
}): NeonNode {
	const h = props.haro;
	const t = props.target;
	const custom = props.custom;
	const items = (): TerminalMenuItem[] =>
		terminalMenuItems(h, t.at, t.active);
	const chosen = (item: TerminalMenuItem): void => {
		choose(h, t.at, item, props.dismiss);
	};
	const [selected, setSelected] = createSignal<int32>(0);
	const [width, setWidth] = createSignal<number>(0);
	const [height, setHeight] = createSignal<number>(0);
	const [panelHeight, setPanelHeight] = createSignal<number>(0);
	const key = (e: NeonEvent): void => {
		e.stopPropagation();
		if (e.code == "Escape") {
			if (!e.repeat) { props.dismiss(); }
			return;
		}
		if (custom() !== null) { return; }
		const rows = items();
		const n = rows.length as int32;
		match (e.code) {
			"ArrowDown" => { setSelected((selected() + 1) % n); },
			"ArrowUp" => { setSelected((selected() + n - 1) % n); },
			"Enter" => {
				const row = e.ctrlKey ? ZOOM_ROW : Math.min(selected(), n - 1);
				chosen(rows[row as int32]);
			},
			_ => {},
		}
	};
	let handle: ViewHandle | null = null;
	onSettled((): Cleanup | null => { handle?.focus(); return null; });
	const stock = (): NeonNode => <MenuRows items={items()}
		selected={selected()}
		select={(row: int32): void => { setSelected(row); }} choose={chosen} />;
	const customContent = (): NeonNode => {
		const render = untrack((): MenuContent | null => custom());
		return render === null ? stock() : render(t, stock);
	};
	return <View style={StyleSheet.absoluteFill}
		onPointerUp={(e: NeonEvent): void => { e.stopPropagation(); }}
		onLayout={(e: NeonEvent): void => {
			setWidth(e.width);
			setHeight(e.height);
		}}>
		<Pressable style={StyleSheet.absoluteFill} onPress={props.dismiss} />
		<View focusable ref={(v: ViewHandle): void => { handle = v; }}
			onKeyDown={key}
			style={{ position: "absolute", width: MENU_WIDTH, maxWidth: "100%",
				padding: 4, borderWidth: 1, borderRadius: 7,
				left: Math.max(0, Math.min(t.x, width() - MENU_WIDTH)),
				top: Math.max(0, Math.min(t.y, height() - panelHeight())),
				borderColor: CHROME_BORDER, backgroundColor: CHROME_PANEL }}
			onLayout={(e: NeonEvent): void => { setPanelHeight(e.height); }}>
			<Show when={custom() !== null} fallback={stock()}>
				{customContent()}
			</Show>
		</View>
	</View>;
}
