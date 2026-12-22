import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	HostNode, MockNode, mockHost, mockNode, render,
} from "../../../../../../neon/src/render/host";
import {
	FrameView, HostId, HostPane, PaneId, CARD_RADIUS, DEFAULT_FRAME_LOOK,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { stylesIn } from "./chromeTestSupport";
import { PaneFrame } from "./paneFrame";
import { px, terminalBodies, twoPanes } from "./paneTestSupport";

function borders(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && (style.borderWidth ?? 0) > 0) { out.push(style); }
	for (const child of root.children) {
		for (const border of borders(child)) { out.push(border); }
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
	if (style !== null && style.borderRadius == CARD_RADIUS &&
		style.overflow == "hidden") { out.push(style); }
	for (const child of root.children) {
		for (const clip of roundedClips(child)) { out.push(clip); }
	}
	return out;
}

test "rounded pane cards preserve terminal geometry and pane lifetime" {
	const [frame, setFrame] = createSignal<FrameView>(twoPanes());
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
			assert card.borderRadius == CARD_RADIUS;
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
			assert body.top == h.metrics.rowHeight() - h.metrics.cellWidth();
			assert body.left == 0 && body.right == 0 && body.bottom == 0;
		}
		const filled = fills(root);
		assert filled.includes("#010101") && filled.includes("#020202"),
			filled.join(" ");
		assert cards[0].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.divider;
		setFrame({ ...frame(),
			layout: { ...frame().layout, focused: 2 as PaneId } });
		flush();
		cards = borders(root);
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert built.length == 2;
		setFrame({ ...frame(), look: { ...frame().look, headers: false } });
		flush();
		for (const body of terminalBodies(root)) { assert body.top == 0; }
		assert built.length == 2;
		setFrame({ ...frame(),
			layout: { ...frame().layout, divider: { cols: 0, rows: 0 } } });
		flush();
		assert borders(root).length == 0;
		assert built.length == 2;
		assert built[0].host == (7 as HostId) && built[1].host == (7 as HostId);
	} finally { dispose(); }
}

test "changing cell metrics fits every terminal body and keeps a column-wide stacked gap" {
	const h = mockSurface();
	const [width, setWidth] = createSignal<float64>(8);
	const [height, setHeight] = createSignal<float64>(16);
	h.metrics.cellWidth = width;
	h.metrics.rowHeight = height;
	const frame: FrameView = { ...h.frame(), look: DEFAULT_FRAME_LOOK,
		layout: { ...h.frame().layout, cols: 80, rows: 25,
			divider: { cols: 1, rows: 2 },
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 80, rows: 12 } },
				{ id: 2 as PaneId, rect: { x: 0, y: 14, cols: 80, rows: 11 } },
			] } };
	h.frame = accessor((): FrameView => frame);
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		for (const cell of [8.0, 10.5]) {
			setWidth(cell);
			setHeight(2 * cell);
			flush();
			const cards = stylesIn(root).filter((s: Style): boolean =>
				s.position == "absolute" && s.overflow == "visible");
			assert cards.length == 2;
			const bodies = terminalBodies(root);
			for (let i: int32 = 0; i < cards.length; i++) {
				const rect = frame.layout.panes[i].rect;
				assert px(cards[i].width) == rect.cols * cell;
				assert px(cards[i].height) - px(bodies[i].top) == rect.rows * height();
			}
			const firstBottom = px(cards[0].top) + px(cards[0].height);
			assert px(cards[1].top) - firstBottom == cell;
		}
	} finally { dispose(); }
}
