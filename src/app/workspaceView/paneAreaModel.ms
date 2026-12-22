import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../neon/src/core/signal";
import { PixelRatio } from "../../../../neon/src/api/pixelRatio";
import { gridSize } from "../../grid/size";
import { CellFont } from "../cellFont";

export interface PaneAreaModel {
	width: float64;
	height: float64;
	cols: int32;
	rows: int32;
	spare: Accessor<float64>;
	setSpare: Setter<float64>;
	spareMeasured: float64;
	refitAll: boolean;
}

export function open(
	this typeof PaneAreaModel,
	cols: int32,
	rows: int32,
): PaneAreaModel {
	const [spare, setSpare] = createSignal<float64>(0);
	return {
		width: 0,
		height: 0,
		cols,
		rows,
		spare,
		setSpare,
		spareMeasured: 0,
		refitAll: false,
	};
}

export function resize(
	this a: PaneAreaModel,
	width: float64,
	height: float64,
	spareTaken: boolean,
): boolean {
	if (width <= 0 || height <= 0) { return false; }
	if (width == a.width && height == a.height) { return false; }
	a.width = width;
	a.height = height;
	a.spareMeasured = spareTaken ? a.spare() : 0;
	return true;
}

export function countCells(
	this a: PaneAreaModel,
	font: CellFont,
	inset: float64,
	spareTaken: boolean,
): boolean {
	if (a.width <= 0) { return false; }
	const margins = 2 * inset;
	const width = a.width + a.spareMeasured - margins;
	const across = Math.max(width, 0) as float32;
	const down = Math.max(a.height - margins, 0) as float32;
	const size = gridSize(
		PixelRatio.getPixelSizeForLayoutSize(across) as int32,
		PixelRatio.getPixelSizeForLayoutSize(down) as int32,
		font.cellPx,
		font.rowPx,
	);
	if (!size.ok) { return false; }
	a.cols = size.value[0];
	a.rows = size.value[1];
	const used = (a.cols as float64) * font.metrics.cellWidth();
	a.setSpare(spareTaken ? Math.max((across as float64) - used, 0) : 0);
	return true;
}
