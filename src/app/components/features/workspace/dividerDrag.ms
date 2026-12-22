import { Accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, Axis, Box, FrameLine, HaroSurface, HostId, Segment,
	dragStep,
} from "../../../../surface/surface";
import { segmentBox } from "./paneGeometry";

export interface DividerDrag {
	line: FrameLine | null;
	host: HostId;
	origin: float64;
}

function grabbed(
	this d: DividerDrag,
	h: HaroSurface,
	s: Segment,
	e: NeonEvent,
): void {
	const f = h.frame();
	const box = segmentBox(s, f, h.metrics);
	const vertical = s.axis == Axis.SideBySide;
	const line = f.layout.lines[s.line];
	const cell = vertical ? h.metrics.cellWidth() : h.metrics.rowHeight();
	const held = ((vertical ? s.x : s.y) - line.at) * cell;
	d.origin = held + (vertical
		? e.x - e.locationX - box.left
		: e.y - e.locationY - box.top);
	d.line = line;
	d.host = f.host;
}

export function dragged(
	this d: DividerDrag,
	h: HaroSurface,
	e: NeonEvent,
): void {
	const held = d.line;
	if (held === null) { return; }
	const f = h.frame();
	const line = e.pressed && f.host == d.host
		? f.layout.lines.find((l: FrameLine): boolean =>
			l.before == held.before && l.axis == held.axis)
		: null;
	if (line === null) { d.line = null; return; }
	const vertical = line.axis == Axis.SideBySide;
	const cell = vertical ? h.metrics.cellWidth() : h.metrics.rowHeight();
	if (cell <= 0) { return; }
	const at = vertical ? e.x : e.y;
	const by = line.dragStep((at - d.origin) / cell, f.layout.divider);
	if (by == 0) { return; }
	h.run({
		kind: AppCommandKind.MoveDivider,
		host: f.host,
		pane: line.before,
		axis: line.axis,
		by: by,
	});
}

export function DividerHandle(props: {
	haro: HaroSurface;
	segment: Accessor<Segment>;
	drag: DividerDrag;
}): NeonNode {
	const h = props.haro;
	const box = (): Box => segmentBox(props.segment(), h.frame(), h.metrics);
	return <View
		style={{
			position: "absolute",
			left: box().left,
			top: box().top,
			width: box().width,
			height: box().height,
			pointerEvents: "box-only",
			cursor: props.segment().axis == Axis.SideBySide
				? "col-resize" : "row-resize",
		}}
		onPointerDown={(e: NeonEvent): void => {
			props.drag.grabbed(h, props.segment(), e);
		}} />;
}
