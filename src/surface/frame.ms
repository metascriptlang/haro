import { Axis, CellRect, DividerCells, PaneId, along } from "../workspace/tree";
import { HostId, HostPane } from "../workspace/hosted";

export struct TerminalMenuProps {
	at: HostPane;
	active: PaneId;
}

export struct LinkClick {
	uri: string;
	kind: string;
	path: string | null;
	at: HostPane;
}

export enum DividerStyle {
	Cell,
	Line,
}

export struct FrameLook {
	style: DividerStyle;
	gapPixels: float64;
	divider: string;
	focusedDivider: string;
	headers: boolean | null;
}

export const DEFAULT_FRAME_LOOK: FrameLook = {
	style: DividerStyle.Cell,
	gapPixels: 0,
	divider: "#2b3036",
	focusedDivider: "#96b2d7",
	headers: true,
};

export struct FramePane {
	id: PaneId;
	rect: CellRect;
}

export struct FrameLine {
	axis: Axis;
	rect: CellRect;
	at: int32;
	before: PaneId;
}

export struct Segment {
	axis: Axis;
	x: int32;
	y: int32;
	length: int32;
	glyphs: string;
	focused: boolean;
	line: int32;
	joinsBefore: boolean;
	joinsAfter: boolean;
}

export struct TitleSpot {
	pane: PaneId;
	x: int32;
	y: int32;
	text: string;
	focused: boolean;
}

export struct FrameLayoutView {
	cols: int32;
	rows: int32;
	divider: DividerCells;
	focused: PaneId;
	zoomed: boolean;
	panes: FramePane[];
	lines: FrameLine[];
	segments: Segment[];
	titles: TitleSpot[];
}

export struct FrameView {
	host: HostId;
	layout: FrameLayoutView;
	look: FrameLook;
	inset: float64;
	spare: float64;
}

export function paneHeaderRows(frame: FrameView): int32 {
	return frame.look.headers !== false ? frame.layout.divider.rows : 0;
}

export struct Box {
	left: float64;
	top: float64;
	width: float64;
	height: float64;
}

export function dragStep(this l: FrameLine, pointerCells: float64, divider: DividerCells): int32 {
	const target = divider.along(l.axis) > 0
		? Math.floor(pointerCells) as int32
		: Math.floor(pointerCells + 0.5) as int32;
	return target - l.at;
}

export function paneBox(
	rect: CellRect,
	cols: int32,
	rows: int32,
	cellWidth: float64,
	rowHeight: float64,
	gapPixels: float64,
): Box {
	const half = gapPixels / 2;
	const left = rect.x > 0 ? half : 0;
	const right = rect.x + rect.cols < cols ? half : 0;
	const top = rect.y > 0 ? half : 0;
	const bottom = rect.y + rect.rows < rows ? half : 0;
	return {
		left: rect.x * cellWidth + left,
		top: rect.y * rowHeight + top,
		width: Math.max(rect.cols * cellWidth - left - right, 0),
		height: Math.max(rect.rows * rowHeight - top - bottom, 0),
	};
}

export function lineBox(
	s: Segment,
	divider: DividerCells,
	cellWidth: float64,
	rowHeight: float64,
	thickness: float64,
): Box {
	const vertical = s.axis == Axis.SideBySide;
	const cell = vertical ? cellWidth : rowHeight;
	const run = vertical ? rowHeight : cellWidth;
	const across = (vertical ? s.x : s.y) * cell + divider.along(s.axis) * cell / 2 - thickness / 2;
	const before = s.joinsBefore ? run / 2 : 0;
	const after = s.joinsAfter ? run / 2 : 0;
	const from = (vertical ? s.y : s.x) * run - before;
	const length = s.length * run + before + after;
	if (vertical) {
		return { left: across, top: from, width: thickness, height: length };
	}
	return { left: from, top: across, width: length, height: thickness };
}
