import { createSignal } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	HostNode, MockNode, mockHost, mockNode, render,
} from "../../../../../../neon/src/render/host";
import {
	FrameView, HostId, HostPane, PaneId, DEFAULT_FRAME_LOOK, paneHeaderRows,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { PANE_GAP, PaneFrame } from "./paneFrame";

function borders(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.borderWidth == 1) { out.push(style); }
	for (const child of root.children) {
		for (const border of borders(child)) { out.push(border); }
	}
	return out;
}

function terminalBodies(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.position == "absolute" &&
		style.overflow == "hidden" && style.bottom == 0 &&
		style.borderRadius !== 10) {
		out.push(style);
	}
	for (const child of root.children) {
		for (const body of terminalBodies(child)) { out.push(body); }
	}
	return out;
}

function fills(root: MockNode): string[] {
	const out: string[] = [];
	const fill = root.style?.backgroundColor ?? null;
	if (fill !== null) { out.push(fill); }
	for (const child of root.children) {
		for (const below of fills(child)) { out.push(below); }
	}
	return out;
}

function roundedClips(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.borderRadius == 10 &&
		style.overflow == "hidden") { out.push(style); }
	for (const child of root.children) {
		for (const clip of roundedClips(child)) { out.push(clip); }
	}
	return out;
}

test "rounded pane cards preserve terminal geometry and pane lifetime" {
	const initial: FrameView = {
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 }, focused: 1 as PaneId, zoomed: false,
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 39, rows: 25 } },
				{ id: 2 as PaneId, rect: { x: 40, y: 0, cols: 40, rows: 25 } },
			],
			lines: [], segments: [], titles: [],
		},
	};
	const [frame, setFrame] = createSignal<FrameView>(initial);
	const h = mockSurface();
	h.frame = frame;
	h.paneBackground = (at: HostPane): string =>
		at.pane == (1 as PaneId) ? "#010101" : "#020202";
	const built: HostPane[] = [];
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => {
			built.push(at);
			return <View style={{ flexGrow: 1 }} />;
		}} />), mockHost(), root as unknown as HostNode);
	try {
		let cards = borders(root);
		assert cards.length == 2 && built.length == 2;
		for (const card of cards) {
			assert card.left == 0 && card.top == 0;
			assert card.right == 0 && card.bottom == 0;
			assert card.borderRadius == 10;
			assert card.pointerEvents == "none";
		}
		const clips = roundedClips(root);
		assert clips.length == 2;
		for (const clip of clips) {
			assert clip.left == 0 && clip.top == 0;
			assert clip.right == 0 && clip.bottom == 0;
		}
		const bodies = terminalBodies(root);
		assert bodies.length == 2;
		for (const body of bodies) {
			assert body.top == h.metrics.rowHeight() - PANE_GAP;
			assert body.left == 0 && body.right == 0 && body.bottom == 0;
		}
		const filled = fills(root);
		assert filled.includes("#010101") && filled.includes("#020202"), filled.join(" ");
		assert cards[0].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.divider;
		setFrame({ ...frame(), layout: { ...frame().layout, focused: 2 as PaneId } });
		flush();
		cards = borders(root);
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert built.length == 2;
		setFrame({ ...frame(), look: { ...frame().look, headers: false } });
		flush();
		for (const body of terminalBodies(root)) { assert body.top == 0; }
		assert built.length == 2;
		setFrame({ ...frame(), layout: { ...frame().layout, divider: { cols: 0, rows: 0 } } });
		flush();
		assert borders(root).length == 0;
		assert built.length == 2;
		assert built[0].host == (7 as HostId) && built[1].host == (7 as HostId);
	} finally { dispose(); }
}

test "headers consume only the rows the stacked divider reserves" {
	const h = mockSurface();
	const frame: FrameView = { ...h.frame(), look: DEFAULT_FRAME_LOOK,
		layout: { ...h.frame().layout, divider: { cols: 1, rows: 1 } } };
	assert paneHeaderRows(frame) == 1;
	assert paneHeaderRows({ ...frame,
		layout: { ...frame.layout, divider: { cols: 1, rows: 2 } } }) == 2;
	assert paneHeaderRows({ ...frame,
		look: { ...frame.look, headers: null } }) == 1;
	assert paneHeaderRows({ ...frame,
		look: { ...frame.look, headers: false } }) == 0;
	assert paneHeaderRows({ ...frame,
		layout: { ...frame.layout, divider: { cols: 0, rows: 0 } } }) == 0;
}
