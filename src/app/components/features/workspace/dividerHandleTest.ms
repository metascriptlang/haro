import { createSignal } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	HostNode, MockNode, mockHost, mockNode, render,
} from "../../../../../../neon/src/render/host";
import {
	Axis, Box, FrameView, HostId, HostPane, PaneId, DEFAULT_FRAME_LOOK,
} from "../../../../surface/surface";
import {
	CommandKind, Workspace, activeTab, apply, create,
} from "../../../../workspace/workspace";
import { mockSurface } from "../../../surfaceTestSupport";
import { stylesIn } from "./chromeTestSupport";
import { frameLayoutView, frameOf } from "./frameLayout";
import { PaneFrame } from "./paneFrame";
import { px, terminalBodies } from "./paneTestSupport";

const MOST_CARD_UNDER_STRIP: float64 = 2;

function boxesWhere(
	root: MockNode,
	pick: (s: Style) => boolean,
	floor: float64 = 0,
): Box[] {
	const out: Box[] = [];
	const style = root.style;
	if (style !== null && pick(style)) {
		const top = px(style.top);
		out.push({ left: px(style.left), top: top, width: px(style.width),
			height: style.height === null && style.bottom == 0
				? floor - top : px(style.height) });
	}
	for (const child of root.children) {
		for (const box of boxesWhere(child, pick, floor)) { out.push(box); }
	}
	return out;
}

function overlaps(a: Box, b: Box): boolean {
	return a.left < b.left + b.width && b.left < a.left + a.width &&
		a.top < b.top + b.height && b.top < a.top + a.height;
}

function bottomOf(b: Box): float64 {
	return b.top + b.height;
}

function describe(b: Box): string {
	return `${b.left},${b.top} ${b.width}x${b.height}`;
}

function titleLineHeight(root: MockNode): float64 {
	let tallest: float64 = 0;
	for (const s of stylesIn(root)) {
		if (s.fontSize !== null && typeof s.height === "number") {
			tallest = Math.max(tallest, px(s.height));
		}
	}
	if (tallest == 0) { throw new Error("no header draws a title line"); }
	return tallest;
}

function stackedStripSits(
	strip: Box,
	cards: Box[],
	headers: float64[],
	titleLine: float64,
	gapPixels: float64,
): void {
	let gapTop: float64 = -1;
	let gapBottom: float64 = -1;
	for (let i: int32 = 0; i < cards.length; i++) {
		const card = cards[i];
		if (card.left >= strip.left + strip.width ||
			strip.left >= card.left + card.width) { continue; }
		const covered = Math.min(bottomOf(card), bottomOf(strip)) -
			Math.max(card.top, strip.top);
		if (covered > MOST_CARD_UNDER_STRIP) {
			throw new Error(`strip ${describe(strip)} covers ${covered} px ` +
				`of card ${describe(card)}`);
		}
		if (bottomOf(card) <= strip.top + MOST_CARD_UNDER_STRIP) {
			gapTop = Math.max(gapTop, bottomOf(card));
			continue;
		}
		gapBottom = gapBottom < 0 ? card.top : Math.min(gapBottom, card.top);
		const titleTop = card.top + (headers[i] - titleLine) / 2;
		if (bottomOf(strip) > titleTop) {
			throw new Error(`strip ${describe(strip)} reaches the title ` +
				`row at ${titleTop} of card ${describe(card)}`);
		}
	}
	if (gapTop < 0 || gapBottom < 0) {
		throw new Error(`strip ${describe(strip)} lies between no two cards`);
	}
	if (gapBottom - gapTop != gapPixels) {
		throw new Error(`stacked gap ${gapBottom - gapTop}, expected ${gapPixels}`);
	}
	if (strip.top + strip.height / 2 != (gapTop + gapBottom) / 2) {
		throw new Error(`strip ${describe(strip)} is off the middle ` +
			`of the gap ${gapTop}..${gapBottom}`);
	}
}

function stripsSitInGaps(splits: Axis[], gapPixels: float64): void {
	const created = Workspace.create({ cols: 1, rows: 2 });
	if (!created.ok) { throw new Error("divider refused"); }
	const w = created.value;
	if (!w.apply({ kind: CommandKind.NewTab }, 80, 25).ok) {
		throw new Error("no tab");
	}
	for (let i: int32 = 0; i < splits.length; i++) {
		const split = w.apply({ kind: CommandKind.Split,
			pane: (i % 2 + 1) as PaneId, axis: splits[i], before: false }, 80, 25);
		if (!split.ok) { throw new Error("split refused"); }
	}
	const tab = w.activeTab();
	if (tab === null) { throw new Error("no tab"); }
	const h = mockSurface();
	const [frame, _setFrame] = createSignal<FrameView>({
		host: 7 as HostId, inset: 4,
		look: { ...DEFAULT_FRAME_LOOK, gapPixels: gapPixels },
		layout: frameOf(tab, 80, 25, w.dividerCells, (id: PaneId): string => "")
			.frameLayoutView(),
	});
	h.frame = frame;
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		const cards = boxesWhere(root, (s: Style): boolean =>
			s.position == "absolute" && s.overflow == "visible",
			25 * h.metrics.rowHeight());
		const headers = terminalBodies(root).map((s: Style): float64 => px(s.top));
		const across = boxesWhere(root, (s: Style): boolean =>
			s.pointerEvents == "box-only" && s.cursor == "col-resize");
		const stacked = boxesWhere(root, (s: Style): boolean =>
			s.pointerEvents == "box-only" && s.cursor == "row-resize");
		const strips = boxesWhere(root, (s: Style): boolean =>
			s.pointerEvents == "box-only");
		if (cards.length != splits.length + 1 || headers.length != cards.length ||
			strips.length != across.length + stacked.length) {
			throw new Error(`${cards.length} cards, ${headers.length} bodies, ` +
				`${strips.length} strips`);
		}
		if ((across.length > 0) != splits.includes(Axis.SideBySide) ||
			(stacked.length > 0) != splits.includes(Axis.Stacked)) {
			throw new Error(`${across.length} side-by-side strips, ` +
				`${stacked.length} stacked strips`);
		}
		for (const strip of across) {
			for (const card of cards) {
				if (overlaps(card, strip)) {
					throw new Error(`strip ${describe(strip)} on card ${describe(card)}`);
				}
			}
		}
		const titleLine = titleLineHeight(root);
		for (const strip of stacked) {
			stackedStripSits(strip, cards, headers, titleLine,
				h.metrics.cellWidth() + gapPixels);
		}
	} finally { dispose(); }
}

test "a side-by-side grab strip stays off every card; a stacked one is centred on its gap, covers at most 2 px of each card and never the title row" {
	stripsSitInGaps([Axis.Stacked], 0);
	stripsSitInGaps([Axis.SideBySide, Axis.Stacked], 0);
	stripsSitInGaps([Axis.SideBySide, Axis.Stacked, Axis.Stacked], 0);
	stripsSitInGaps([Axis.SideBySide, Axis.Stacked], 4);
}
