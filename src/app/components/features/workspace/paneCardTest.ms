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
	FrameView, HostId, HostPane, PaneId, DEFAULT_FRAME_LOOK,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { PaneFrame } from "./paneFrame";

function borders(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.borderWidth == 1) { out.push(style); }
	for (const child of root.children) {
		for (const border of borders(child)) { out.push(border); }
	}
	return out;
}

test "pane cards draw outside terminal cells and do not own pane lifetime" {
	const initial: FrameView = {
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: 1, focused: 1 as PaneId,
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
			assert card.left == -1 && card.top == -1;
			assert card.right == -1 && card.bottom == -1;
			assert card.pointerEvents == "none";
		}
		assert cards[0].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.divider;
		setFrame({ ...frame(), layout: { ...frame().layout, focused: 2 as PaneId } });
		flush();
		cards = borders(root);
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert built.length == 2;
		setFrame({ ...frame(), layout: { ...frame().layout, divider: 0 } });
		flush();
		assert borders(root).length == 0;
		assert built.length == 2;
		assert built[0].host == (7 as HostId) && built[1].host == (7 as HostId);
	} finally { dispose(); }
}
