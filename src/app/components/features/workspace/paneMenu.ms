import { Accessor, createSignal, untrack } from "../../../../../../neon/src/core/signal";
import { onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Pressable, View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { StyleSheet } from "../../../../../../neon/src/api/styleSheet";
import {
	AppCommandKind, Axis, ChromeCaption, ChromeIcon, ChromeText, FramePane, HaroSurface,
	HostPane, PaneId, CHROME_BORDER, CHROME_MUTED, CHROME_PANEL, CHROME_SELECTED, CHROME_STRONG,
	ICON_CLOSE, ICON_SPLIT_DOWN, ICON_SPLIT_RIGHT, ICON_UNZOOM, ICON_ZOOM,
} from "../../../../surface/surface";

export struct PaneMenuTarget { at: HostPane; active: PaneId; x: number; y: number }

type MenuContent = (target: PaneMenuTarget, stock: () => NeonNode) => NeonNode;

export struct TerminalMenuItem { label: string; icon: string; key: string; run: () => void }

export function terminalMenuItems(h: HaroSurface, at: HostPane, active: PaneId): TerminalMenuItem[] {
	const zoomed = h.frame().layout.zoomed;
	const rows: TerminalMenuItem[] = [
		{ label: "Split right", icon: ICON_SPLIT_RIGHT, key: "", run: (): void => { h.run({ kind: AppCommandKind.SplitPane, axis: Axis.SideBySide, before: false, pane: at }); } },
		{ label: "Split down", icon: ICON_SPLIT_DOWN, key: "", run: (): void => { h.run({ kind: AppCommandKind.SplitPane, axis: Axis.Stacked, before: false, pane: at }); } },
		{ label: zoomed ? "Unzoom" : "Zoom", icon: zoomed ? ICON_UNZOOM : ICON_ZOOM, key: "Ctrl+Enter", run: (): void => { h.run({ kind: AppCommandKind.ZoomPane, pane: at }); } },
	];
	if (active != at.pane && active == h.frame().layout.focused) {
		rows.push({ label: "Swap with active pane", icon: "↔", key: "", run: (): void => { h.run({ kind: AppCommandKind.SwapPanes, pane: at, target: active }); } });
	}
	rows.push({ label: "Close pane", icon: ICON_CLOSE, key: "", run: (): void => { h.run({ kind: AppCommandKind.ClosePane, pane: at }); } });
	return rows;
}

export function chooseMenuItem(h: HaroSurface, at: HostPane, item: TerminalMenuItem): void {
	const f = h.frame();
	const valid = f.host == at.host && f.layout.panes.some((p: FramePane): boolean => p.id == at.pane);
	h.run({ kind: AppCommandKind.DismissPaneMenu });
	if (valid) { item.run(); }
}

export function TerminalMenuRow(props: {
	item: Accessor<TerminalMenuItem>; selected: Accessor<boolean>; hover: () => void; press: () => void;
}): NeonNode {
	return <Pressable style={{ height: 29, flexDirection: "row", alignItems: "center", paddingHorizontal: 8,
		gap: 8, borderRadius: 4, backgroundColor: props.selected() ? CHROME_SELECTED : "transparent" }}
		onHoverIn={(e: NeonEvent): void => { props.hover(); }}
		onPress={(e: NeonEvent): void => { props.press(); }}>
		<View style={{ width: 16, alignItems: "center" }}>
			<Show when={props.item().icon == "↔"} fallback={<ChromeIcon icon={props.item().icon} color={CHROME_MUTED} />}>
				<ChromeText text="↔" color={CHROME_MUTED} />
			</Show>
		</View>
		<View style={{ flexGrow: 1 }}><ChromeText text={props.item().label} color={CHROME_STRONG} /></View>
		<Show when={props.item().key != ""}><ChromeCaption text={props.item().key} color={CHROME_MUTED} /></Show>
	</Pressable>;
}

export function TerminalMenuItems(props: { haro: HaroSurface; at: HostPane; active: PaneId }): NeonNode {
	const [selected, select] = createSignal<int32>(-1);
	return <For each={terminalMenuItems(props.haro, props.at, props.active)} keyed={(i: TerminalMenuItem): string => i.label}>
		{(item: Accessor<TerminalMenuItem>, index: Accessor<number>): NeonNode =>
			<TerminalMenuRow item={item()} selected={selected() == index()}
				hover={(): void => { select(index() as int32); }}
				press={(): void => { chooseMenuItem(props.haro, props.at, item()); }} />}
	</For>;
}

export function PaneMenu(props: {
	haro: HaroSurface; menu: Accessor<PaneMenuTarget | null>; dismiss: () => void;
	custom?: Accessor<MenuContent | null>;
}): NeonNode {
	const targets = (): PaneMenuTarget[] => {
		const t = props.menu();
		return t === null ? [] : [t];
	};
	return <For each={targets()} keyed={(t: PaneMenuTarget): string => `${t.at.host as int32}:${t.at.pane as int32}`}>
		{(t: Accessor<PaneMenuTarget>): NeonNode => <OpenMenu haro={props.haro}
			target={t()} dismiss={props.dismiss}
			custom={props.custom?.() ?? null} />}
	</For>;
}

function OpenMenu(props: {
	haro: HaroSurface; target: PaneMenuTarget; dismiss: () => void;
	custom: Accessor<MenuContent | null>;
}): NeonNode {
	const h = props.haro;
	const t = props.target;
	const at = t.at;
	const items = (): TerminalMenuItem[] => terminalMenuItems(h, at, t.active);
	const choose = (item: TerminalMenuItem): void => {
		const f = h.frame();
		const valid = f.host == at.host && f.layout.panes.some((p: FramePane): boolean => p.id == at.pane);
		props.dismiss();
		if (valid) { item.run(); }
	};
	const [selected, select] = createSignal<int32>(0);
	const [width, setWidth] = createSignal<number>(0);
	const [height, setHeight] = createSignal<number>(0);
	const [panelHeight, setPanelHeight] = createSignal<number>(0);
	const custom = props.custom;
	const key = (e: NeonEvent): void => {
		e.stopPropagation();
		if (e.code == "Escape") { if (!e.repeat) { props.dismiss(); } return; }
		if (custom() !== null) { return; }
		const rows = items();
		const n = rows.length as int32;
		if (e.code == "ArrowDown") { select((selected() + 1) % n); }
		else if (e.code == "ArrowUp") { select((selected() + n - 1) % n); }
		else if (e.code == "Enter") { choose(rows[e.ctrlKey ? 2 : Math.min(selected(), n - 1) as int32]); }
	};
	let handle: ViewHandle | null = null;
	onSettled((): Cleanup | null => { handle?.focus(); return null; });
	const row = (item: Accessor<TerminalMenuItem>, index: Accessor<number>): NeonNode =>
		<TerminalMenuRow item={item()} selected={selected() == index()}
			hover={(): void => { select(index() as int32); }} press={(): void => { choose(item()); }} />;
	const stock = (): NeonNode =>
		<For each={items()} keyed={(i: TerminalMenuItem): string => i.label}>{row}</For>;
	const customContent = (): NeonNode => {
		const render = untrack((): MenuContent | null => custom());
		return render === null ? stock() : render(t, stock);
	};
	return <View style={StyleSheet.absoluteFill}
		onPointerUp={(e: NeonEvent): void => { e.stopPropagation(); }}
		onLayout={(e: NeonEvent): void => { setWidth(e.width); setHeight(e.height); }}>
		<Pressable style={StyleSheet.absoluteFill} onPress={props.dismiss} />
		<View focusable ref={(v: ViewHandle): void => { handle = v; }} onKeyDown={key}
			style={{ position: "absolute", width: 228, maxWidth: "100%", padding: 4,
				borderWidth: 1, borderRadius: 7,
				left: Math.max(0, Math.min(t.x, width() - 228)),
				top: Math.max(0, Math.min(t.y, height() - panelHeight())),
				borderColor: CHROME_BORDER, backgroundColor: CHROME_PANEL }}
			onLayout={(e: NeonEvent): void => { setPanelHeight(e.height); }}>
			<Show when={custom() !== null} fallback={stock()}>
				{customContent()}
			</Show>
		</View>
	</View>;
}
