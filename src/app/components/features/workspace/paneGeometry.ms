import {
	Axis, Box, CellMetrics, DividerStyle, FrameView, HaroSurface, Segment,
	lineBox, paneHeaderRows,
} from "../../../../surface/surface";

export const PANE_MARGIN: float64 = 6;
const MIN_GRAB_PIXELS: float64 = 6;
const LINE_GRAB_PIXELS: float64 = 7;

export function paneGutter(h: HaroSurface): float64 {
	const f = h.frame();
	const split = f.layout.divider.cols * h.metrics.cellWidth() +
		f.look.gapPixels;
	return Math.max(0, split - f.inset);
}

function headerGap(v: FrameView, m: CellMetrics): float64 {
	return Math.min(v.layout.divider.cols * m.cellWidth(),
		paneHeaderRows(v) * m.rowHeight());
}

export function paneHeaderHeight(v: FrameView, m: CellMetrics): float64 {
	return paneHeaderRows(v) * m.rowHeight() - headerGap(v, m);
}

function underHeader(s: Segment, v: FrameView): boolean {
	return s.axis == Axis.Stacked && paneHeaderRows(v) > 0;
}

export function grabbable(s: Segment, v: FrameView): boolean {
	return !underHeader(s, v) || s.y == v.layout.lines[s.line].at;
}

function cellBox(s: Segment, cellWidth: float64, rowHeight: float64): Box {
	const vertical = s.axis == Axis.SideBySide;
	return {
		left: s.x * cellWidth,
		top: s.y * rowHeight,
		width: vertical ? cellWidth : s.length * cellWidth,
		height: vertical ? s.length * rowHeight : rowHeight,
	};
}

function headerGapBox(s: Segment, v: FrameView, m: CellMetrics): Box {
	const gap = headerGap(v, m);
	const grab = v.look.gapPixels + Math.max(gap, MIN_GRAB_PIXELS);
	const gapMiddle = s.y * m.rowHeight() + gap / 2;
	return {
		left: s.x * m.cellWidth(),
		top: gapMiddle - grab / 2,
		width: s.length * m.cellWidth(),
		height: grab,
	};
}

export function segmentBox(s: Segment, v: FrameView, m: CellMetrics): Box {
	if (underHeader(s, v)) { return headerGapBox(s, v, m); }
	const cellWidth = m.cellWidth();
	const rowHeight = m.rowHeight();
	return match (v.look.style) {
		DividerStyle.Cell => cellBox(s, cellWidth, rowHeight),
		DividerStyle.Line => lineBox(s, v.layout.divider, cellWidth, rowHeight,
			LINE_GRAB_PIXELS),
	};
}
