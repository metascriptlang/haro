import { KeyMod } from "../keys/keys";
import { Action, Keybind } from "../input/bindings";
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
import { Pointer, Spot } from "../input/pointer";
import { Wheel } from "../input/wheel";
import { Held } from "../input/paste";
import {
	MouseGeometry,
	ScrollReport,
	Vt,
	VtError,
	allMarked,
	cursorPoint,
	scrollBottom,
	scrollLines,
	scrollReport,
	selection,
	selectionSet,
	unitAt,
} from "../vt/vt";
import { MouseButton } from "./mouseButton";
import { Term, TermError, fit, vtFailed } from "./term";
import { Direction } from "../workspace/workspace";

export enum ClipRead {
	Paste,
	Answer,
}

export struct Asks {
	copy: string | null;
	opens: Vec<string>;
	actions: Vec<Action>;
	views: Vec<string>;
	reads: int32;
	close: boolean;
}

export function none(this typeof Asks): Asks {
	return { copy: null, opens: [], actions: [], views: [], reads: 0, close: false };
}

export struct Hit {
	at: Spot;
	x: float64;
	y: float64;
	scale: float64;
	mods: BitSet<KeyMod>;
	cell: MouseGeometry;
}

export interface Controls {
	pointer: Pointer;
	wheel: Wheel;
	held: Held | null;
	reading: string | null;
	button: MouseButton;
	autoscroll: int32;
	keybinds: Vec<Keybind>;
	consumedKey: string;
	ended: boolean;
	asks: Asks;
	waiting: Vec<ClipRead>;
	openSides: BitSet<Direction>;
}

export function open(this typeof Controls): Controls {
	return {
		pointer: Pointer.open(),
		wheel: Wheel.open(),
		held: null,
		reading: null,
		button: MouseButton.None,
		autoscroll: 0,
		keybinds: [],
		consumedKey: "",
		ended: false,
		asks: Asks.none(),
		waiting: [],
		openSides: Direction.Left | Direction.Right | Direction.Up | Direction.Down,
	};
}

export function vtOf(this t: Term): Vt | null {
	const s = t.session;
	if (s === null) { return null; }
	return s.vt;
}

export function takeAsks(this c: Controls): Asks {
	const asks = c.asks;
	c.asks = Asks.none();
	return asks;
}

export function askRead(this c: Controls, kind: ClipRead): void {
	c.waiting.push(kind);
	c.asks.reads += 1;
}

export function holding(this c: Controls): boolean {
	return c.held !== null || c.reading !== null || c.ended;
}

export function refit(
	this c: Controls,
	t: Term,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<boolean, TermError> {
	const reflows = cols != t.cols;
	const fitted = t.fit(cols, rows, cellWidth, cellHeight);
	const vt = t.vtOf();
	if (fitted.ok && reflows && vt !== null) { try c.pointer.clear(vt); }
	return fitted;
}

export function typed(this c: Controls, t: Term): Result<boolean, TermError> {
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	const bottom = try vt.atBottom();
	if (c.pointer.sel === null && bottom) { return Result.ok(false); }
	try c.pointer.clear(vt);
	vt.scrollBottom();
	return Result.ok(true);
}

export function selectAll(this c: Controls, vt: Vt): Result<void, VtError> {
	const all = try vt.allMarked();
	if (all === null) { return Result.ok(null); }
	const sel = Selection.press(Unit.Cell, all.range.start.pointRange(), false).drag(all.range.end.pointRange());
	c.pointer.sel = sel;
	c.pointer.dragging = false;
	return vt.selectionSet(sel.marked());
}

function current(this c: Controls, vt: Vt): Result<Selection | null, VtError> {
	const now = try vt.selection();
	if (now === null) { return Result.ok(null); }
	const owned = c.pointer.sel;
	if (owned !== null && owned.marked() == now) {
		const same: Selection | null = owned;
		return Result.ok(same);
	}
	const rebuilt: Selection | null = Selection.press(Unit.Cell, now.range.start.pointRange(), now.block)
		.drag(now.range.end.pointRange());
	return Result.ok(rebuilt);
}

function place(this c: Controls, vt: Vt, sel: Selection): Result<void, VtError> {
	c.pointer.sel = sel;
	c.pointer.dragging = false;
	return vt.selectionSet(sel.marked());
}

function moved(at: Point, step: Step, cols: int32, bar: ScrollReport): Point {
	const lastRow = bar.total - 1;
	const lastCol = cols - 1;
	return match (step) {
		Step.Left => at.col > 0 ?
			{ row: at.row, col: at.col - 1 } :
			{ row: Math.max(at.row - 1, 0), col: at.row > 0 ? lastCol : 0 },
		Step.Right => at.col < lastCol ?
			{ row: at.row, col: at.col + 1 } :
			{ row: Math.min(at.row + 1, lastRow), col: at.row < lastRow ? 0 : lastCol },
		Step.Up => ({ row: Math.max(at.row - 1, 0), col: at.col }),
		Step.Down => ({ row: Math.min(at.row + 1, lastRow), col: at.col }),
		Step.PageUp => ({ row: Math.max(at.row - bar.len, 0), col: at.col }),
		Step.PageDown => ({ row: Math.min(at.row + bar.len, lastRow), col: at.col }),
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

function adjustSelection(this c: Controls, t: Term, vt: Vt, step: Step): Result<boolean, TermError> {
	const sel = try c.current(vt);
	if (sel === null) { return Result.err(TermError.NoSelection); }
	const bar = try vt.scrollReport();
	const held = sel.ends();
	const to = moved(held.end, step, t.cols, bar);
	try c.place(vt, Selection.press(Unit.Cell, held.start.pointRange(), sel.block).drag(to.pointRange()));
	reveal(vt, to.row, bar);
	return Result.ok(true);
}

export function selectBy(this c: Controls, t: Term, request: SelectRequest): Result<boolean, TermError> {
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
