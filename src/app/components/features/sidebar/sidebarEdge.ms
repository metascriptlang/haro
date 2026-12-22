import { Accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind,
	HaroSurface,
	draggedSidebarCols,
	sidebarPixels,
} from "../../../../surface/surface";

const GRAB_PIXELS: float64 = 8;

export interface SidebarDrag {
	held: boolean;
	from: float64;
	width: float64;
}

function columnPixels(h: HaroSurface): float64 {
	return sidebarPixels(h.sidebarCols(), h.metrics.cellWidth());
}

export function shownPixels(h: HaroSurface): float64 {
	return columnPixels(h) + h.frame().spare;
}

function grabbed(this d: SidebarDrag, h: HaroSurface, e: NeonEvent): void {
	if (e.button != 1) { return; }
	d.held = true;
	d.from = e.x;
	d.width = columnPixels(h);
}

export function dragged(
	this d: SidebarDrag,
	h: HaroSurface,
	left: boolean,
	e: NeonEvent,
): void {
	if (!d.held) { return; }
	if (!e.pressed) { d.held = false; return; }
	const moved = left ? e.x - d.from : d.from - e.x;
	const cols = draggedSidebarCols(d.width + moved, h.metrics.cellWidth());
	if (cols != h.sidebarCols()) {
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: cols });
	}
}

export function SidebarEdge(props: {
	haro: HaroSurface;
	left: Accessor<boolean>;
	drag: SidebarDrag;
}): NeonNode {
	const h = props.haro;
	const at = (): float64 => shownPixels(h) - GRAB_PIXELS / 2;
	return <View
		style={{
			position: "absolute", top: 0, bottom: 0, width: GRAB_PIXELS,
			cursor: "col-resize",
			left: props.left() ? at() : null,
			right: props.left() ? null : at(),
		}}
		onPointerDown={(e: NeonEvent): void => { props.drag.grabbed(h, e); }} />;
}
