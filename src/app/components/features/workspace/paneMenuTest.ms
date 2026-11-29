import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { render } from "../../../../../../neon/src/render/host";
import { neonEvent } from "../../../../../../neon/src/render/event";
import { createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
import { View } from "../../../../../../neon/src/components/primitives";
import { DevNode } from "../../../../../../neon/src/devtools/driver";
import { Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../../void/src/void2d/types";
import { DEFAULT_FONT } from "../../../../../../void/src/void2d/font";
import { AppCommand, AppCommandKind, Axis, HaroSurface, HostPane, PaneId } from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import { PaneMenu, PaneMenuTarget } from "./paneMenu";
import { PaneFrame } from "./paneFrame";

function label(n: DevNode, name: string): DevNode | null {
	if (n.tag == "text" && n.text == name) { return n; }
	for (const child of n.children) {
		const found = label(child, name);
		if (found !== null) { return found; }
	}
	return null;
}

test "right click keeps focus, fits the menu, and dispatches to the clicked pane" {
	registerChromeFont();
	const base = mockSurface();
	const commands: AppCommand[] = [];
	const h: HaroSurface = { ...base, run: (c: AppCommand): void => { commands.push(c); },
		metrics: { ...base.metrics, cellWidth: accessor((): number => 10), rowHeight: accessor((): number => 20) },
		frame: accessor(() => ({ ...base.frame(), inset: 0, layout: { ...base.frame().layout,
			cols: 60, rows: 20, focused: 1 as PaneId, panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 29, rows: 20 } },
				{ id: 2 as PaneId, rect: { x: 30, y: 0, cols: 30, rows: 20 } },
			] } })) };
	const [menu, setMenu] = createSignal<PaneMenuTarget | null>(null);
	let swaps = 0;
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const dispose = render(element(<View style={{ flexGrow: 1 }}>
		<PaneFrame haro={h} pane={() => <View />} contextMenu={(at: HostPane, x: number, y: number): void => {
			setMenu({ at: at, active: h.frame().layout.focused, x: x, y: y });
		}} />
		<PaneMenu haro={h} menu={menu}
			dismiss={(): void => { setMenu(null); flush(); }} swap={(at: HostPane, active: PaneId): void => {
				assert at.pane == (2 as PaneId) && active == (1 as PaneId); swaps++;
			}} />
	</View>), vh.host, vh.root);
	const layout = (): void => { flush(); vh.layout(600, 400); flush(); vh.layout(600, 400); };
	const open = (x: float32): void => {
		vh.pointerDown(x, 392, 2); vh.pointerUp(x, 392, 2); layout();
		assert menu() !== null;
	};
	try {
		layout();
		for (const name of ["Split right", "Split down", "Zoom", "Swap with active pane", "Close pane"]) {
			open(592);
			const snap = vh.snapshot();
			const hint = label(snap, "Ctrl+Enter")!;
			const zoom = label(snap, "Zoom")!;
			assert hint.x > zoom.x && hint.y < zoom.y + zoom.h && hint.x + hint.w <= 600;
			const node = label(snap, name)!;
			assert node.y + node.h <= 400;
			vh.pointerDown(node.x + 2, node.y + 2, 1); vh.pointerUp(node.x + 2, node.y + 2, 1); layout();
			assert menu() === null;
		}
		assert swaps == 1 && commands.length == 4;
		const a = commands[0]; const b = commands[1]; const z = commands[2]; const c = commands[3];
		assert a.kind == AppCommandKind.SplitPane && a.axis == Axis.SideBySide && a.pane!.pane == (2 as PaneId);
		assert b.kind == AppCommandKind.SplitPane && b.axis == Axis.Stacked && b.pane!.pane == (2 as PaneId);
		assert z.kind == AppCommandKind.ZoomPane && z.pane!.pane == (2 as PaneId);
		assert c.kind == AppCommandKind.ClosePane && c.pane!.pane == (2 as PaneId);
		open(70);
		assert label(vh.snapshot(), "Swap with active pane") === null;
		const esc = neonEvent("keydown"); esc.code = "Escape"; vh.keyDown(esc); layout();
		assert menu() === null && commands.length == 4;
	} finally { dispose(); }
}
