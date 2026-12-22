import { flush } from "../../../../../../neon/src/core/runtime";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { fitRows } from "../../../frame";
import { paintCursor } from "../../content/cursor";
import { invalidate } from "../paste/pasteDialogModel";
import { PaneModel, notify } from "./paneModel";
import { refresh } from "./paneRefresh";

const RESIZE_SETTLE_MS = 25;

function placeAt(this m: PaneModel, left: number, top: number): void {
	if (left == m.left() && top == m.top()) { return; }
	m.setLeft(left);
	m.setTop(top);
	flush();
	m.cursor.paintCursor();
}

export function placeCursor(this m: PaneModel): void {
	const grid = m.grid;
	if (grid === null) { return; }
	const box = grid.getBoundingClientRect();
	if (box.width <= 0 || box.height <= 0) { return; }
	m.placeAt(box.x, box.y);
}

export function laidOut(this m: PaneModel, e: NeonEvent): void {
	if (e.width <= 0 || e.height <= 0) { return; }
	m.layoutWidth = e.width;
	m.notify(m.notice.text);
	m.dialog.invalidate();
	m.placeCursor();
	m.refresh();
}

function settleSizeSoon(this m: PaneModel): void {
	if (m.closed || m.sizeTimer !== null) { return; }
	m.sizeTimer = setTimeout((): void => {
		m.sizeTimer = null;
		m.io.settleSize();
	}, RESIZE_SETTLE_MS);
}

export function fitGrid(
	this m: PaneModel,
	cols: int32,
	rows: int32,
	cellPx: int32,
	rowPx: int32,
): void {
	m.mouseGeometry = {
		cellWidth: cellPx,
		cellHeight: rowPx,
		width: cols * cellPx,
		height: rows * rowPx,
		padLeft: 0,
		padTop: 0,
		padRight: 0,
		padBottom: 0,
	};
	m.cursor.paintCursor();
	m.cols = cols;
	m.rows = rows;
	m.io.fit(cols, rows, cellPx, rowPx);
	m.settleSizeSoon();
	m.view.fitRows(rows);
	m.refresh();
}
