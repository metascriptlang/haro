import { clear } from "../input/pointer";
import {
	Point,
	SelectOp,
	SelectRequest,
	Selection,
	Step,
	Unit,
	drag,
	ends,
	marked,
	pointRange,
	press,
} from "../select/select";
import {
	ScrollReport,
	Vt,
	VtError,
	allMarked,
	cursorPoint,
	scrollLines,
	scrollReport,
	selection,
	selectionSet,
	unitAt,
} from "../vt/vt";
import { Controls } from "./controls";
import { Term, TermError, vtFailed, vtOf } from "./term";

function current(this c: Controls, vt: Vt): Result<Selection | null, VtError> {
	const now = try vt.selection();
	if (now === null) { return Result.ok(null); }
	const owned = c.pointer.sel;
	if (owned !== null && owned.marked() == now) {
		const same: Selection | null = owned;
		return Result.ok(same);
	}
	const rebuilt: Selection | null = Selection.press(
		Unit.Cell,
		now.range.start.pointRange(),
		now.block,
	).drag(now.range.end.pointRange());
	return Result.ok(rebuilt);
}

function place(
	this c: Controls,
	vt: Vt,
	sel: Selection,
): Result<void, VtError> {
	c.pointer.sel = sel;
	c.pointer.dragging = false;
	return vt.selectionSet(sel.marked());
}

export function selectAll(this c: Controls, vt: Vt): Result<void, VtError> {
	const all = try vt.allMarked();
	if (all === null) { return Result.ok(null); }
	const { start, end } = all.range;
	const sel = Selection.press(Unit.Cell, start.pointRange(), false)
		.drag(end.pointRange());
	return c.place(vt, sel);
}

function moved(at: Point, step: Step, cols: int32, bar: ScrollReport): Point {
	const lastRow = bar.total - 1;
	const lastCol = cols - 1;
	return match (step) {
		Step.Left => at.col > 0
			? { row: at.row, col: at.col - 1 }
			: { row: Math.max(at.row - 1, 0), col: at.row > 0 ? lastCol : 0 },
		Step.Right => at.col < lastCol
			? { row: at.row, col: at.col + 1 }
			: {
					row: Math.min(at.row + 1, lastRow),
					col: at.row < lastRow ? 0 : lastCol,
				},
		Step.Up => ({ row: Math.max(at.row - 1, 0), col: at.col }),
		Step.Down => ({ row: Math.min(at.row + 1, lastRow), col: at.col }),
		Step.PageUp => ({ row: Math.max(at.row - bar.len, 0), col: at.col }),
		Step.PageDown => ({
			row: Math.min(at.row + bar.len, lastRow),
			col: at.col,
		}),
		Step.Home => ({ row: 0, col: 0 }),
		Step.End => ({ row: lastRow, col: lastCol }),
		Step.LineStart => ({ row: at.row, col: 0 }),
		Step.LineEnd => ({ row: at.row, col: lastCol }),
	};
}

function reveal(vt: Vt, row: int32, bar: ScrollReport): void {
	if (row < bar.offset) {
		vt.scrollLines(row - bar.offset);
	} else if (row >= bar.offset + bar.len) {
		vt.scrollLines(row - (bar.offset + bar.len - 1));
	}
}

function adjustSelection(
	this c: Controls,
	t: Term,
	vt: Vt,
	step: Step,
): Result<boolean, TermError> {
	const sel = try c.current(vt);
	if (sel === null) { return Result.err(TermError.NoSelection); }
	const bar = try vt.scrollReport();
	const held = sel.ends();
	const to = moved(held.end, step, t.cols, bar);
	try c.place(
		vt,
		Selection.press(Unit.Cell, held.start.pointRange(), sel.block).drag(
			to.pointRange(),
		),
	);
	reveal(vt, to.row, bar);
	return Result.ok(true);
}

export function selectBy(
	this c: Controls,
	t: Term,
	request: SelectRequest,
): Result<boolean, TermError> {
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	match (request.op) {
		SelectOp.Clear => {
			try c.pointer.clear(vt);
			return Result.ok(true);
		},
		SelectOp.Adjust => { return c.adjustSelection(t, vt, request.step); },
		SelectOp.AtCursor => {
			const at = try vt.cursorPoint();
			const range = try vt.unitAt(request.unit, at);
			try c.place(vt, Selection.press(request.unit, range, false));
			return Result.ok(true);
		},
		SelectOp.At => {
			const bar = try vt.scrollReport();
			if (request.at.row >= bar.total || request.at.col >= t.cols) {
				return Result.err(TermError.SelectionOutside);
			}
			const range = try vt.unitAt(request.unit, request.at);
			try c.place(vt, Selection.press(request.unit, range, false));
			return Result.ok(true);
		},
	}
}
