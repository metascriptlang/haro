import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { publishScale } from "../../../../../../neon/src/api/dimensions";
import { PixelRatio } from "../../../../../../neon/src/api/pixelRatio";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, MockNode, fireEventWith, mockHost, mockNode, render,
} from "../../../../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, HaroSurface, PaneId, SidebarHost, TitleButtons,
	TitleStrip,
	CARD_RADIUS,
} from "../../../../surface/surface";
import { eventNodes, mockSurface } from "../../../surfaceTestSupport";
import { GridNavigation } from "../../layout/gridNavigation";
import { registerChromeFont } from "../../ui/chromeText";
import { machine, rig, stylesIn, voidHost } from "./chromeTestSupport";
import { PaneFrame } from "./paneFrame";
import { PANE_MARGIN, paneGutter, paneHeaderHeight } from "./paneGeometry";
import { StatusBar } from "./statusBar";
import { TAB_HEIGHT, TAB_RADIUS } from "./tab";
import { EDGE, TopBar } from "./topBar";
import {
	WINDOW_BUTTON_HEIGHT, WINDOW_BUTTON_WIDTH, WindowButtons,
} from "./windowButtons";

test "without a native title strip the top bar leaves one margin on both sides of the tabs" {
	const root = mockNode("root");
	const dispose = render(element(<TopBar haro={mockSurface()} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert stylesIn(root).some((s: Style): boolean =>
			s.height == TAB_HEIGHT + 2 * PANE_MARGIN && s.alignItems == "center" &&
			s.paddingTop == s.paddingBottom);
	} finally { dispose(); }
}

test "the top bar keeps the traffic lights clear and drags the window only from its bare strip" {
	const base = mockSurface();
	const commands: AppCommand[] = [];
	const haro: HaroSurface = { ...base,
		hosts: accessor((): SidebarHost[] => [machine(7, true)]),
		titleBar: accessor((): TitleStrip => ({
			height: 60, leading: 69, buttons: TitleButtons.None,
		})),
		run: (c: AppCommand): void => { commands.push(c); } };
	const root = mockNode("root");
	const dispose = render(element(<TopBar haro={haro} />),
		mockHost(), root as unknown as HostNode);
	try {
		const all = stylesIn(root);
		assert all.some((s: Style): boolean =>
			s.height == 60 && s.flexDirection == "row");
		assert all.some((s: Style): boolean => s.paddingLeft == 69 + EDGE);
		const pressable = eventNodes(root, "onPointerDown");
		const drags = pressable.filter((n: MockNode): boolean => {
			const before = commands.length;
			const e = neonEvent("pointerdown");
			e.button = 1;
			fireEventWith(n, "onPointerDown", e);
			const dragged = commands.length > before &&
				commands[commands.length - 1].kind == AppCommandKind.StartWindowDrag;
			return dragged;
		});
		assert drags.length == 2, `${drags.length} of ${pressable.length}`;
		assert commands.some((c: AppCommand): boolean =>
			c.kind == AppCommandKind.ToggleSidebar);
		assert commands.some((c: AppCommand): boolean =>
			c.kind == AppCommandKind.SelectTab);
		assert commands.filter((c: AppCommand): boolean =>
			c.kind == AppCommandKind.StartWindowDrag).length == 2;
	} finally { dispose(); }
}

test "where the system draws no title bar buttons the row ends with minimize, maximize or restore, and close, and the tabs still start at the pane border" {
	registerChromeFont();
	const base = mockSurface();
	const commands: AppCommand[] = [];
	const [buttons, setButtons] =
		createSignal<TitleButtons>(TitleButtons.None);
	const h: HaroSurface = { ...base,
		hosts: accessor((): SidebarHost[] => [machine(7, true)]),
		titleBar: accessor((): TitleStrip => ({
			height: 32, leading: 0, buttons: buttons(),
		})),
		frame: accessor(() => ({ ...base.frame(),
			layout: { ...base.frame().layout, cols: 80, rows: 24 } })),
		run: (c: AppCommand): void => { commands.push(c); } };
	const root = mockNode("root");
	const dispose = render(element(<TopBar haro={h} />),
		mockHost(), root as unknown as HostNode);
	const widths = (): MockNode[] => eventNodes(root, "onPointerEnter");
	const basis = (): float64 => stylesIn(root)
		.map((s: Style): float64 =>
			typeof s.flexBasis == "number" ? s.flexBasis : 0)
		.reduce((a: float64, b: float64): float64 => Math.max(a, b), 0);
	try {
		assert widths().length == 0;
		const tabs = basis();
		setButtons(TitleButtons.Maximize);
		flush();
		assert widths().length == 3, `${widths().length}`;
		assert tabs - basis() == 3 * WINDOW_BUTTON_WIDTH, `${tabs} ${basis()}`;
		for (const button of widths()) {
			fireEventWith(button, "onPress", neonEvent("press"));
		}
		assert commands.map((c: AppCommand): string => c.kind.toString())
			.join(",") == "MinimizeWindow,ToggleMaximizeWindow,CloseWindow",
			commands.map((c: AppCommand): string => c.kind.toString()).join(",");
	} finally { dispose(); }
}

test "the window learns where the maximize button is once it has a size, again when its width moves the button, and that it is gone with the buttons" {
	registerChromeFont();
	const base = mockSurface();
	const placed: string[] = [];
	const [buttons, setButtons] =
		createSignal<TitleButtons>(TitleButtons.Maximize);
	const h: HaroSurface = { ...base,
		hosts: accessor((): SidebarHost[] => [machine(7, true)]),
		titleBar: accessor((): TitleStrip => ({
			height: 60, leading: 0, buttons: buttons(),
		})),
		run: (c: AppCommand): void => {
			if (c.kind == AppCommandKind.PlaceMaximizeButton) {
				placed.push(`${c.x},${c.y} ${c.width}x${c.height}`);
			}
		} };
	const at = (width: float64): string =>
		`${width - 2 * WINDOW_BUTTON_WIDTH},0 ${WINDOW_BUTTON_WIDTH}x${WINDOW_BUTTON_HEIGHT}`;
	const inTheTabRow = (): NeonNode => <TopBar haro={h} />;
	const inTheCorner = (): NeonNode => <GridNavigation reserved={0}
		rowHeight={h.metrics.rowHeight}
		bar={() => <TopBar haro={h} buttonsInCorner={true} />}
		corner={() => <WindowButtons haro={h} />}
		body={() => <View style={{ flexGrow: 1 }} />} />;
	for (const mounted of [inTheTabRow, inTheCorner]) {
		setButtons(TitleButtons.Maximize);
		flush();
		placed.length = 0;
		const vh = voidHost();
		const dispose = render(element(<>{mounted()}</>), vh.host, vh.root);
		try {
			vh.layout(0.0, 0.0);
			for (const width of [900, 1200]) {
				vh.layout(width as float32, 600.0);
				assert placed.at(-1) == at(width), placed.join(" | ");
			}
			setButtons(TitleButtons.None);
			flush();
			assert placed.at(-1) == "0,0 0x0", placed.join(" | ");
		} finally { dispose(); }
	}
}

test "a double-click on the bare strip asks the window for its title bar action on the release" {
	const r = rig();
	try {
		const spacer = eventNodes(r.root, "onPointerUp");
		assert spacer.length == 1, `${spacer.length}`;
		const fire = (name: string, x: number): void => {
			const e = neonEvent(
				name == "onPointerDown" ? "pointerdown" : "pointerup",
			);
			e.button = 1;
			e.x = x;
			fireEventWith(spacer[0], name, e);
		};
		const ran = (): string => r.commands
			.map((c: AppCommand): string => c.kind.toString()).join(",");
		fire("onPointerDown", 10);
		fire("onPointerUp", 10);
		fire("onPointerDown", 11);
		assert ran() == "StartWindowDrag";
		fire("onPointerUp", 11);
		assert r.commands.length == 2 &&
			r.commands[1].kind == AppCommandKind.TitleBarDoubleClick;
		fire("onPointerDown", 10);
		fire("onPointerDown", 10);
		fire("onPointerUp", 40);
		assert r.commands.length == 3 &&
			r.commands[2].kind == AppCommandKind.StartWindowDrag, ran();
	} finally { r.dispose(); }
}

test "the first tab starts at the snapped pane border and sits halfway from window top to pane top" {
	registerChromeFont();
	const scale = PixelRatio.get();
	const fontScale = PixelRatio.getFontScale();
	publishScale(2, fontScale);
	const [inset, setInset] = createSignal<float64>(0);
	const [cell, setCell] = createSignal<float64>(8);
	const base = mockSurface();
	const h: HaroSurface = { ...base,
		titleBar: accessor((): TitleStrip => ({
			height: 32, leading: 69, buttons: TitleButtons.None,
		})),
		hosts: accessor((): SidebarHost[] => [machine(7, true)]),
		metrics: { ...base.metrics, cellWidth: cell,
			rowHeight: accessor((): float64 => 19.5) },
		frame: accessor(() => ({ ...base.frame(), inset: inset(),
			look: { ...base.frame().look, gapPixels: 4 },
			layout: { ...base.frame().layout, cols: 204, rows: 53,
			divider: { cols: 1, rows: 2 },
			panes: [{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 101, rows: 53 } },
				{ id: 2 as PaneId, rect: { x: 102, y: 0, cols: 102, rows: 53 } }] } })),
	};
	const vh = voidHost();
	const header = (): float64 => paneHeaderHeight(h.frame(), h.metrics);
	const dispose = render(element(<View style={{ flexGrow: 1 }}>
		<GridNavigation rowHeight={h.metrics.rowHeight}
			reserved={header() + 2 * inset()}
			paneInset={(): float64 => inset()}
			bar={() => <TopBar haro={h} />}
			body={() => <View style={{ flexGrow: 1, flexDirection: "row" }}>
				<View style={{ width: 160 }} />
				<View style={{ flexGrow: 1, marginRight: paneGutter(h) }}>
					<View style={{ height: header() }} />
					<PaneFrame haro={h} remainderAtLeft={() => true}
						pane={() => <View />} />
				</View>
			</View>} />
		<StatusBar haro={h} />
	</View>), vh.host, vh.root);
	try {
		for (const padding of [0, 4, 16]) {
			setInset(padding);
			flush();
			for (const extra of [0, 1, 3]) {
				setCell(8 + extra / 2.0);
				flush();
				const width = 160 + 204 * cell() + padding +
					Math.max(padding as float64, cell() + 4) + extra;
				const height = 1129 + 3 * padding + extra;
				vh.layout(width as float32, height as float32, 2);
				const tabs = vh.tree.nodes.flatMap((n) => n !== null &&
					n.style?.borderRadius == TAB_RADIUS ? [vh.describe(n)] : []);
				const panes = vh.tree.nodes.flatMap((n) => n !== null &&
					n.style?.pointerEvents == "none" &&
					n.style?.borderRadius == CARD_RADIUS ? [vh.describe(n)] : []);
				assert tabs.length == 2 && panes.length == 2;
				panes.sort((a, b) => a.x - b.x);
				const split = panes[1].x - panes[0].x - panes[0].w;
				const edge = width - panes[1].x - panes[1].w;
				assert split == cell() + 4 &&
					edge == Math.max(padding as float32, split),
					`cell ${cell()}, padding ${padding}: split ${split}, ` +
					`right edge ${edge}`;
				const t = tabs[0];
				const p = panes[0];
				const below = p.y - t.y - t.h;
				assert t.x == p.x && t.y == below,
					`${width}x${height}: left ${t.x}/${p.x}; above/below ${t.y}/${below}`;
			}
		}
	} finally { dispose(); publishScale(scale, fontScale); }
}
