import { flush } from "../../../../../../neon/src/core/runtime";
import { Style } from "../../../../../../neon/src/render/style";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	MockNode, fireEventWith, mockToString,
} from "../../../../../../neon/src/render/host";
import {
	FrameView, HostId, PaneId, CARD_RADIUS, DEFAULT_FRAME_LOOK,
} from "../../../../surface/surface";
import { eventNodes } from "../../../surfaceTestSupport";

export function twoPanes(): FrameView {
	return {
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 },
			focused: 1 as PaneId, zoomed: false,
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 39, rows: 25 } },
				{ id: 2 as PaneId, rect: { x: 40, y: 0, cols: 40, rows: 25 } },
			],
			lines: [], segments: [], titles: [],
		},
	};
}

export function terminalBodies(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.position == "absolute" &&
		style.overflow == "hidden" && style.bottom == 0 &&
		style.borderRadius !== CARD_RADIUS) {
		out.push(style);
	}
	for (const child of root.children) {
		for (const body of terminalBodies(child)) { out.push(body); }
	}
	return out;
}

export function px(v: number | string | null): float64 {
	if (typeof v === "number") { return v as float64; }
	throw new Error(`a pane frame box holds ${v ?? "null"}, not pixels`);
}

export function pressIcon(root: MockNode, glyph: string): void {
	const hits = eventNodes(root, "onPointerDown")
		.filter((n: MockNode): boolean => mockToString(n).includes(glyph));
	if (hits.length == 0) { throw new Error(`no button draws ${glyph}`); }
	const e = neonEvent("pointerdown");
	e.button = 1;
	fireEventWith(hits[hits.length - 1], "onPointerDown", e);
	flush();
}
