import { List, createList } from "../../../neon/src/core/list";
import { TextSpan } from "../../../neon/src/render/hostTypes";
import {
	Decor,
	FrameError,
	FrameRows,
	Shown,
	empty,
	planRows,
} from "../controller/rows";
import { CellInk, GridLine, LineRun } from "../grid/lines";
import { Link } from "../screen/linksGrid";
import { Cursor, Rgb, Underline, Vt } from "../vt/vt";
import { Styles, empty, spansOf } from "./spans";

export interface RowSlot {
	line: GridLine;
	spans: TextSpan[];
}

export function blank(this typeof RowSlot): RowSlot {
	return {
		line: { text: "", runs: [], widths: [], cursorCell: null, cursorInk: null },
		spans: [],
	};
}

export function applyRows(
	grid: List<RowSlot>,
	styles: Styles,
	f: FrameRows,
): int32 {
	let chars: int32 = 0;
	const last = grid.length() - 1;
	for (let i = 0; i < f.scrolled; i++) { grid.move(0, last); }
	for (let i = 0; i < f.rows.length; i++) {
		chars += f.rows[i].line.text.length as int32;
		const line = f.rows[i].line;
		grid.set(f.rows[i].y, {
			line: line,
			spans: styles.spansOf(line, f.background),
		});
	}
	return chars;
}

export function fitGrid(grid: List<RowSlot>, rows: int32): void {
	const have = grid.length() as int32;
	for (let i = have; i < rows; i++) { grid.push(RowSlot.blank()); }
	for (let i = have; i > rows; i--) { grid.remove(i - 1); }
}

export interface View {
	grid: List<RowSlot>;
	styles: Styles;
	background: Rgb;
	hover: Link | null;
}

export function open(this typeof View): View {
	return {
		grid: createList<RowSlot>([]),
		styles: Styles.empty(),
		background: { r: 0, g: 0, b: 0 },
		hover: null,
	};
}

export function underlined(this l: GridLine, from: int32, to: int32): GridLine {
	let runs: Vec<LineRun> = [];
	let at: int32 = 0;
	for (const run of l.runs) {
		const end = at + run.units;
		const a = Math.max(from, at) as int32;
		const b = Math.min(to, end) as int32;
		if (a >= b || run.underline != Underline.None) {
			runs.push(run);
		} else {
			if (a > at) { runs.push({ ...run, units: a - at }); }
			runs.push({ ...run, units: b - a, underline: Underline.Single });
			if (b < end) { runs.push({ ...run, units: end - b }); }
		}
		at = end;
	}
	return { ...l, runs: runs };
}

function respan(this v: View, y: int32, link: Link | null): void {
	if (y < 0 || y >= (v.grid.length() as int32)) { return; }
	const line = v.grid.at(y).line;
	let shown = line;
	if (link !== null) {
		for (const s of link.stretches) {
			if (s.row == y) { shown = shown.underlined(s.from, s.to); }
		}
	}
	v.grid.set(y, { line: line, spans: v.styles.spansOf(shown, v.background) });
}

export function showHover(this v: View, link: Link | null): void {
	const was = v.hover;
	if (was == link) { return; }
	v.hover = null;
	if (was !== null) {
		for (const s of was.stretches) { v.respan(s.row, null); }
	}
	v.hover = link;
	if (link !== null) {
		for (const s of link.stretches) { v.respan(s.row, link); }
	}
}

function repaints(this link: Link, f: FrameRows): boolean {
	for (const s of link.stretches) {
		for (const r of f.rows) {
			if (r.y == s.row) { return true; }
		}
	}
	return false;
}

function dropMovedHover(this v: View, f: FrameRows): void {
	const link = v.hover;
	if (link === null) { return; }
	if (f.scrolled != 0 || link.repaints(f)) { v.showHover(null); }
}

export function fitRows(this v: View, rows: int32): void {
	fitGrid(v.grid, rows);
}

export function accepts(this v: View, f: FrameRows): boolean {
	const unchanged = f.scrolled == 0 && f.rows.length == 0;
	return unchanged || f.height == (v.grid.length() as int32);
}

export function paint(this v: View, f: FrameRows): int32 {
	v.dropMovedHover(f);
	v.background = f.background;
	return applyRows(v.grid, v.styles, f);
}

export function repaintCursor(this v: View, f: FrameRows): void {
	if (!v.accepts(f)) { return; }
	v.dropMovedHover(f);
	const _chars = applyRows(v.grid, v.styles, f);
}

export function text(this v: View, y: int32): string {
	return v.grid.at(y).line.text.trimEnd();
}

export function applyFrame(
	grid: List<RowSlot>,
	styles: Styles,
	ref shown: Vec<Shown>,
	vt: Vt,
	ink: CellInk | null,
): Result<Cursor | null, FrameError> {
	const planned = try shown.planRows(vt, ink, Decor.empty());
	const _chars = applyRows(grid, styles, planned.rows);
	return Result.ok(planned.cursor);
}
