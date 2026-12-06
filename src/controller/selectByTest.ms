import { Marked, Point, SelectOp, SelectRequest, Step, Unit } from "../select/select";
import { selectedText, selection } from "../vt/vt";
import { Controls, selectBy, vtOf } from "./controls";
import { Term, TermError } from "./term";
import { Sink, lines, offsetOf, onTerm } from "./terminalRig";

const TEXT = "hello world\r\nsecond line";

function point(row: int32, col: int32): Point {
	return { row: row, col: col };
}

function at(row: int32, col: int32, unit: Unit): SelectRequest {
	return { op: SelectOp.At, at: point(row, col), unit: unit, step: Step.Left };
}

function cursorUnit(unit: Unit): SelectRequest {
	return { op: SelectOp.AtCursor, at: point(0, 0), unit: unit, step: Step.Left };
}

function adjust(step: Step): SelectRequest {
	return { op: SelectOp.Adjust, at: point(0, 0), unit: Unit.Cell, step: step };
}

const CLEAR: SelectRequest = { op: SelectOp.Clear, at: point(0, 0), unit: Unit.Cell, step: Step.Left };

function marked(t: Term): Marked | null {
	const vt = vtOf(t);
	if (vt === null) { throw new Error("marked: the terminal has no session"); }
	const read = vt.selection();
	if (!read.ok) { throw new Error("marked: the selection cannot be read"); }
	return read.value;
}

function text(t: Term): string {
	const vt = vtOf(t);
	if (vt === null) { throw new Error("text: the terminal has no session"); }
	const read = vt.selectedText();
	return read.ok ? (read.value ?? "") : "unreadable";
}

function span(a: Point, b: Point): string {
	return `${a.row}:${a.col}>${b.row}:${b.col}`;
}

function ends(c: Controls): string {
	const sel = c.pointer.sel;
	if (sel === null) { return "none"; }
	const held = sel.ends();
	return span(held.start, held.end);
}

function did(r: Result<boolean, TermError>): boolean {
	return r.ok && r.value;
}

test "select at a cell marks that cell, that word or that line" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert did(c.selectBy(t, at(0, 6, Unit.Cell)));
		const cell = marked(t);
		assert cell !== null && cell.range.start == point(0, 6) && cell.range.end == point(0, 6);
		assert did(c.selectBy(t, at(0, 7, Unit.Word)));
		const word = marked(t);
		assert word !== null && word.range.start == point(0, 6) && word.range.end == point(0, 10);
		assert text(t) == "world";
		assert did(c.selectBy(t, at(1, 3, Unit.Line)));
		const line = marked(t);
		assert line !== null && line.range.start == point(1, 0);
		assert text(t) == "second line";
	}).ok;
}

test "select replaces the selection a pane already had" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert did(c.selectBy(t, at(0, 0, Unit.Word)));
		assert did(c.selectBy(t, at(1, 0, Unit.Word)));
		const now = marked(t);
		assert now !== null && now.range.start == point(1, 0);
		assert text(t) == "second";
	}).ok;
}

test "select at a cell beyond the screen is refused by name" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const row = c.selectBy(t, at(99, 0, Unit.Cell));
		assert !row.ok && row.error == TermError.SelectionOutside;
		const col = c.selectBy(t, at(0, 20, Unit.Cell));
		assert !col.ok && col.error == TermError.SelectionOutside;
		assert marked(t) === null;
	}).ok;
}

test "select at the cursor marks the unit under the cursor" {
	assert onTerm("hello world\r\nfoo bar\x1b[3D", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert did(c.selectBy(t, cursorUnit(Unit.Cell)));
		const cell = marked(t);
		assert cell !== null && cell.range.start == point(1, 4) && cell.range.end == point(1, 4);
		assert did(c.selectBy(t, cursorUnit(Unit.Word)));
		assert text(t) == "bar";
		assert did(c.selectBy(t, cursorUnit(Unit.Line)));
		assert text(t) == "foo bar";
	}).ok;
}

test "select at the cursor counts rows from the oldest history when the view is scrolled up" {
	assert onTerm(lines(30) + "tail", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const s = t.session;
		assert s !== null;
		if (s === null) { return; }
		s.vt.scrollLines(-10);
		assert did(c.selectBy(t, cursorUnit(Unit.Line)));
		assert text(t) == "tail";
	}).ok;
}

test "adjust moves the moving end and keeps the anchor, before it too" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert did(c.selectBy(t, at(0, 4, Unit.Cell)));
		assert did(c.selectBy(t, adjust(Step.Right)));
		assert ends(c) == span(point(0, 4), point(0, 5));
		const forward = marked(t);
		assert forward !== null && forward.range.start == point(0, 4) && forward.range.end == point(0, 5);
		assert did(c.selectBy(t, adjust(Step.Left)));
		assert did(c.selectBy(t, adjust(Step.Left)));
		assert ends(c) == span(point(0, 4), point(0, 3));
		const backward = marked(t);
		assert backward !== null && backward.range.start == point(0, 3) && backward.range.end == point(0, 4);
	}).ok;
}

test "adjust steps one cell or row, wrapping at the ends of a row" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert did(c.selectBy(t, at(0, 4, Unit.Cell)));
		assert did(c.selectBy(t, adjust(Step.Down)));
		assert ends(c) == span(point(0, 4), point(1, 4));
		assert did(c.selectBy(t, adjust(Step.Up)));
		assert ends(c) == span(point(0, 4), point(0, 4));
		assert did(c.selectBy(t, adjust(Step.LineEnd)));
		assert ends(c) == span(point(0, 4), point(0, 19));
		assert did(c.selectBy(t, adjust(Step.Right)));
		assert ends(c) == span(point(0, 4), point(1, 0));
		assert did(c.selectBy(t, adjust(Step.Left)));
		assert ends(c) == span(point(0, 4), point(0, 19));
		assert did(c.selectBy(t, adjust(Step.LineStart)));
		assert ends(c) == span(point(0, 4), point(0, 0));
		assert did(c.selectBy(t, adjust(Step.End)));
		assert ends(c) == span(point(0, 4), point(4, 19));
		assert did(c.selectBy(t, adjust(Step.Home)));
		assert ends(c) == span(point(0, 4), point(0, 0));
	}).ok;
}

test "adjust on a selection the controller does not own starts from the vt's ordered range" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const s = t.session;
		assert s !== null;
		if (s === null) { return; }
		assert s.vt.selectionSet({ range: { start: point(0, 2), end: point(0, 5) }, block: false }).ok;
		assert did(c.selectBy(t, adjust(Step.Right)));
		assert ends(c) == span(point(0, 2), point(0, 6));
	}).ok;
}

test "page up scrolls the view to keep the moving end visible" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const top = offsetOf(t);
		assert top > 10;
		assert did(c.selectBy(t, at(top + 2, 3, Unit.Cell)));
		assert offsetOf(t) == top;
		assert did(c.selectBy(t, adjust(Step.PageUp)));
		assert ends(c) == span(point(top + 2, 3), point(top - 3, 3));
		assert offsetOf(t) == top - 3;
		assert did(c.selectBy(t, adjust(Step.Up)));
		assert offsetOf(t) == top - 4;
		assert did(c.selectBy(t, adjust(Step.Home)));
		assert offsetOf(t) == 0;
		assert did(c.selectBy(t, adjust(Step.End)));
		assert offsetOf(t) == top;
	}).ok;
}

test "adjust without a selection fails by name and leaves the pane unselected" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const none = c.selectBy(t, adjust(Step.Right));
		assert !none.ok && none.error == TermError.NoSelection;
		assert marked(t) === null;
	}).ok;
}

test "clear drops the selection and the controller's record of it" {
	assert onTerm(TEXT, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert did(c.selectBy(t, at(0, 0, Unit.Word)));
		assert marked(t) !== null && c.pointer.sel !== null;
		assert did(c.selectBy(t, CLEAR));
		assert marked(t) === null && c.pointer.sel === null;
		const again = c.selectBy(t, adjust(Step.Right));
		assert !again.ok && again.error == TermError.NoSelection;
	}).ok;
}
