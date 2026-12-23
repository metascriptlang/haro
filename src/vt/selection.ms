import {
	GhosttyFormatterFormat,
	GhosttyGridRef,
	GhosttyPointCoordinate,
	GhosttyPointTag,
	GhosttyResult,
	GhosttySelection,
	GhosttySelectionOrder,
	GhosttyTerminal,
	GhosttyTerminalData,
	GhosttyTerminalOption,
	GhosttyTerminalSelectLineOptions,
	GhosttyTerminalSelectWordOptions,
	GhosttyTerminalSelectionFormatOptions,
	size_t,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import {
	Marked,
	Point,
	Range,
	Unit,
} from "../select/select";
import { Vt } from "./terminal";
import {
	checked,
	pointOf,
	selectAll,
	selectLine,
	selectWord,
	selectionFormat,
	selectionOrdered,
	terminalGet,
	terminalSet,
	unset,
	vtGridRef,
} from "./vtNative";
import { VtError } from "./vtTypes";

function screenRef(terminal: GhosttyTerminal, at: Point): Result<GhosttyGridRef, VtError> {
	let gridRef: GhosttyGridRef;
	const screen = GhosttyPointTag.GHOSTTY_POINT_TAG_SCREEN;
	const r = vtGridRef(terminal, screen, at.col, at.row, gridRef);
	try checked(r, VtError.SelectFailed);
	return Result.ok(gridRef);
}

function screenPoint(terminal: GhosttyTerminal, gridRef: GhosttyGridRef): Result<Point, VtError> {
	let at = gridRef;
	let c: GhosttyPointCoordinate;
	const screen = GhosttyPointTag.GHOSTTY_POINT_TAG_SCREEN;
	try checked(pointOf(terminal, at, screen, c), VtError.SelectFailed);
	return Result.ok({ row: c.y as int32, col: c.x as int32 });
}

function markedOf(terminal: GhosttyTerminal, selection: GhosttySelection): Result<Marked, VtError> {
	let given = selection;
	let ordered: GhosttySelection = { size: sizeof GhosttySelection as size_t };
	const forward = GhosttySelectionOrder.GHOSTTY_SELECTION_ORDER_FORWARD;
	try checked(selectionOrdered(terminal, given, forward, ordered), VtError.SelectFailed);
	const start = try screenPoint(terminal, ordered.start);
	const end = try screenPoint(terminal, ordered.end);
	return Result.ok({ range: { start: start, end: end }, block: selection.rectangle });
}

function markedFound(
	terminal: GhosttyTerminal,
	r: GhosttyResult,
	selection: GhosttySelection,
): Result<Marked | null, VtError> {
	if (r == GhosttyResult.GHOSTTY_NO_VALUE) { return Result.ok(null); }
	try checked(r, VtError.SelectFailed);
	return Result.ok(try markedOf(terminal, selection));
}

export function cursorPoint(this vt: Vt): Result<Point, VtError> {
	let x: uint16 = 0;
	let y: uint16 = 0;
	const cursorX = GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_CURSOR_X;
	const cursorY = GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_CURSOR_Y;
	try checked(terminalGet(vt.terminal, cursorX, x), VtError.ReadFailed);
	try checked(terminalGet(vt.terminal, cursorY, y), VtError.ReadFailed);
	let gridRef: GhosttyGridRef;
	const active = GhosttyPointTag.GHOSTTY_POINT_TAG_ACTIVE;
	try checked(vtGridRef(vt.terminal, active, x as int32, y as int32, gridRef), VtError.SelectFailed);
	return screenPoint(vt.terminal, gridRef);
}

export function selectionSet(this vt: Vt, m: Marked): Result<void, VtError> {
	let selection: GhosttySelection = {
		size: sizeof GhosttySelection as size_t,
		start: try screenRef(vt.terminal, m.range.start),
		end: try screenRef(vt.terminal, m.range.end),
		rectangle: m.block,
	};
	const option = GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_SELECTION;
	try checked(terminalSet(vt.terminal, option, selection), VtError.SelectFailed);
	return Result.ok(null);
}

export function selectionClear(this vt: Vt): Result<void, VtError> {
	const option = GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_SELECTION;
	return checked(unset(vt.terminal, option, null), VtError.SelectFailed);
}

export function selection(this vt: Vt): Result<Marked | null, VtError> {
	let selection: GhosttySelection = { size: sizeof GhosttySelection as size_t };
	const key = GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_SELECTION;
	const r = terminalGet(vt.terminal, key, selection);
	return markedFound(vt.terminal, r, selection);
}

function wordAt(this vt: Vt, at: Point): Result<Marked | null, VtError> {
	let options: GhosttyTerminalSelectWordOptions = {
		size: sizeof GhosttyTerminalSelectWordOptions as size_t,
		ref: try screenRef(vt.terminal, at),
	};
	let selection: GhosttySelection = { size: sizeof GhosttySelection as size_t };
	return markedFound(vt.terminal, selectWord(vt.terminal, options, selection), selection);
}

function lineAt(this vt: Vt, at: Point): Result<Marked | null, VtError> {
	let options: GhosttyTerminalSelectLineOptions = {
		size: sizeof GhosttyTerminalSelectLineOptions as size_t,
		ref: try screenRef(vt.terminal, at),
		semantic_prompt_boundary: true,
	};
	let selection: GhosttySelection = { size: sizeof GhosttySelection as size_t };
	return markedFound(vt.terminal, selectLine(vt.terminal, options, selection), selection);
}

export function allMarked(this vt: Vt): Result<Marked | null, VtError> {
	let selection: GhosttySelection = { size: sizeof GhosttySelection as size_t };
	return markedFound(vt.terminal, selectAll(vt.terminal, selection), selection);
}

export function unitAt(this vt: Vt, unit: Unit, at: Point): Result<Range, VtError> {
	const here: Range = { start: at, end: at };
	return match (unit) {
		Unit.Cell => Result.ok(here),
		Unit.Line => {
			const line = try vt.lineAt(at);
			if (line === null) { return Result.ok(here); }
			return Result.ok(line.range);
		},
		Unit.Word => {
			const word = try vt.wordAt(at);
			if (word !== null) { return Result.ok(word.range); }
			return Result.ok(here);
		},
	};
}

function plainText(): GhosttyTerminalSelectionFormatOptions {
	return {
		size: sizeof GhosttyTerminalSelectionFormatOptions as size_t,
		emit: GhosttyFormatterFormat.GHOSTTY_FORMATTER_FORMAT_PLAIN,
		unwrap: true,
		trim: true,
	};
}

export function selectedText(this vt: Vt): Result<string | null, VtError> {
	return vt.textOf(plainText());
}

// The live screen as plain text, wherever the view is scrolled to and whatever
// is selected, with a wrapped line in one piece.
export function screenText(this vt: Vt): Result<string, VtError> {
	const active = GhosttyPointTag.GHOSTTY_POINT_TAG_ACTIVE;
	let cols: uint16 = 0;
	let rows: uint16 = 0;
	const width = GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_COLS;
	const height = GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_ROWS;
	try checked(terminalGet(vt.terminal, width, cols), VtError.ReadFailed);
	try checked(terminalGet(vt.terminal, height, rows), VtError.ReadFailed);
	let start: GhosttyGridRef;
	let end: GhosttyGridRef;
	const right = (cols as int32) - 1;
	const bottom = (rows as int32) - 1;
	try checked(vtGridRef(vt.terminal, active, 0, 0, start), VtError.ReadFailed);
	try checked(vtGridRef(vt.terminal, active, right, bottom, end), VtError.ReadFailed);
	let whole: GhosttySelection = {
		size: sizeof GhosttySelection as size_t,
		start: start,
		end: end,
		rectangle: false,
	};
	let options = plainText();
	options.selection = whole as Ptr<GhosttySelection>;
	return Result.ok((try vt.textOf(options)) ?? "");
}

function textOf(
	this vt: Vt,
	options: GhosttyTerminalSelectionFormatOptions,
): Result<string | null, VtError> {
	let buf: Vec<uint8> = new Array(4096);
	let written: size_t = 0;
	let r = selectionFormat(vt.terminal, options, buf, written);
	if (r == GhosttyResult.GHOSTTY_OUT_OF_SPACE) {
		buf = new Array(written as int32);
		r = selectionFormat(vt.terminal, options, buf, written);
	}
	if (r == GhosttyResult.GHOSTTY_NO_VALUE) { return Result.ok(null); }
	try checked(r, VtError.ReadFailed);
	return Result.ok(buf[0..(written as int32)].asString());
}
