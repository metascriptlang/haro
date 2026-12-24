import { createList } from "../../../neon/src/core/list";
import { FrameRows, Shown, fitShown } from "../controller/rows";
import { BLACK, RED, WHITE, lineOf, run } from "../grid/lineRig";
import { CellInk } from "../grid/lines";
import { Link } from "../screen/linksGrid";
import { Marked } from "../select/select";
import { Underline, Vt } from "../vt/vt";
import { hexOf } from "./colorText";
import {
	RowSlot,
	View,
	accepts,
	applyFrame,
	blank,
	fitRows,
	open,
	paint,
	repaintCursor,
	showHover,
	text,
	underlined,
} from "./frame";
import { Styles, empty } from "./spans";

test "a cursor that moves along its row rebuilds that row, so a ligature under it splits" {
	const created = Vt.create(12, 2);
	assert created.ok;
	if (created.ok) {
		const vt = created.value;
		const grid = createList<RowSlot>([RowSlot.blank(), RowSlot.blank()]);
		let shown: Vec<Shown> = [];
		fitShown(shown, 2);
		const styles = Styles.empty();
		vt.writeText("a->b");
		assert applyFrame(grid, styles, shown, vt, null).ok;
		assert grid.at(0).spans[0].text == "a->b";
		vt.writeText("\x1b[1;3H");
		assert applyFrame(grid, styles, shown, vt, null).ok;
		assert grid.at(0).line.cursorCell === 2;
		assert grid.at(0).spans.length == 3;
		assert grid.at(0).spans[1].text == ">";
		vt.writeText("\x1b[2;1H");
		assert applyFrame(grid, styles, shown, vt, null).ok;
		assert grid.at(0).line.cursorCell === null;
		assert grid.at(0).spans.length == 1;
		vt.free();
	}
}

function backgroundOf(slot: RowSlot, i: int32): string {
	return slot.spans[i].style!.backgroundColor ?? "none";
}

test "a lit cursor colours its cell and moves with it, rebuilding only the rows it changes" {
	const created = Vt.create(12, 3);
	assert created.ok;
	if (created.ok) {
		const vt = created.value;
		const grid = createList<RowSlot>([
			RowSlot.blank(),
			RowSlot.blank(),
			RowSlot.blank(),
		]);
		let shown: Vec<Shown> = [];
		fitShown(shown, 3);
		const styles = Styles.empty();
		const lit: CellInk = { fg: null, bg: RED };
		vt.writeText("ab\r\ncd\r\nef\x1b[2;3H");
		assert applyFrame(grid, styles, shown, vt, lit).ok;
		assert grid.at(1).spans.length == 2;
		assert grid.at(1).spans[1].text == " ";
		assert grid.at(1).line.block?.cell === 2;
		assert backgroundOf(grid.at(1), 1) == "none";
		assert grid.at(0).spans.length == 1;
		const untouched = grid.at(2);
		vt.writeText("\x1b[1;2H");
		assert applyFrame(grid, styles, shown, vt, lit).ok;
		assert grid.at(0).spans[1].text == "b";
		assert grid.at(0).line.block?.cell === 1;
		assert grid.at(1).spans.length == 1 && grid.at(1).line.block === null;
		assert grid.at(2) === untouched;
		vt.free();
	}
}

test "selected cells, a wide one included, draw with their colours swapped" {
	const created = Vt.create(12, 2);
	assert created.ok;
	if (created.ok) {
		const vt = created.value;
		const grid = createList<RowSlot>([RowSlot.blank(), RowSlot.blank()]);
		let shown: Vec<Shown> = [];
		fitShown(shown, 2);
		const styles = Styles.empty();
		vt.writeText("ab\u4e2dc");
		const marked: Marked = {
			range: { start: { row: 0, col: 1 }, end: { row: 0, col: 2 } },
			block: false,
		};
		assert vt.selectionSet(marked).ok;
		assert applyFrame(grid, styles, shown, vt, null).ok;
		const colors = vt.palette();
		assert colors.ok;
		if (colors.ok) {
			const spans = grid.at(0).spans;
			assert spans.length == 3;
			assert spans[1].text == "b\u4e2d";
			assert spans[1].style!.color == hexOf(colors.value.bg);
			assert spans[1].style!.backgroundColor == hexOf(colors.value.fg);
			assert spans[2].style!.backgroundColor === undefined;
		}
		vt.free();
	}
}

test "an underline over a range splits the runs it crosses and leaves the rest and underlined runs alone" {
	const l = lineOf("abcdef", [
		run(3, WHITE, BLACK, Underline.None),
		run(2, WHITE, BLACK, Underline.Double),
		run(1, RED, BLACK, Underline.None),
	]);
	const u = l.underlined(1, 6);
	assert u.runs.length == 4;
	assert u.runs[0].units == 1 && u.runs[0].underline == Underline.None;
	assert u.runs[1].units == 2 && u.runs[1].underline == Underline.Single;
	assert u.runs[2].units == 2 && u.runs[2].underline == Underline.Double;
	assert u.runs[3].units == 1 && u.runs[3].underline == Underline.Single;
	assert u.runs[3].fg == RED;
	assert l.underlined(4, 4).runs.length == l.runs.length;
	assert l.underlined(6, 9).runs.length == l.runs.length;
}

function hoverOn(y: int32, from: int32, to: int32): Link {
	return { uri: "https://x.io", stretches: [{ row: y, from: from, to: to }] };
}

function rowsOf(y: int32, text: string): FrameRows {
	const l = lineOf(text, [
		run(text.length as int32, WHITE, BLACK, Underline.None),
	]);
	return {
		height: 3,
		scrolled: 0,
		rows: [{ y: y, line: l }],
		background: BLACK,
	};
}

function underlinedText(this v: View, y: int32): string {
	let out = "";
	for (const span of v.grid.at(y).spans) {
		if (span.style!.textDecorationLine == "underline") { out += span.text; }
	}
	return out;
}

test "a hovered link is underlined on screen, cleared when the pointer leaves, and dropped when its row repaints" {
	const v = View.open();
	v.fitRows(3);
	assert v.paint(rowsOf(0, "see https://x.io ok")) == 19;
	v.showHover(hoverOn(0, 4, 16));
	assert v.underlinedText(0) == "https://x.io";
	assert v.grid.at(0).spans.length == 3;
	v.showHover(hoverOn(1, 0, 3));
	assert v.underlinedText(0) == "";
	assert v.grid.at(0).spans.length == 1;
	v.showHover(hoverOn(0, 0, 3));
	assert v.underlinedText(0) == "see";
	assert v.paint(rowsOf(2, "other")) == 5;
	assert v.underlinedText(0) == "see";
	assert v.paint(rowsOf(0, "see https://x.io ok")) == 19;
	assert v.hover === null;
	assert v.underlinedText(0) == "";
	v.showHover(hoverOn(0, 0, 3));
	v.showHover(null);
	assert v.underlinedText(0) == "";
}

test "a scroll drops the hover before the rows move, so no underline stays on a row that left" {
	const v = View.open();
	v.fitRows(2);
	assert v.paint(rowsOf(0, "link")) == 4;
	v.showHover(hoverOn(0, 0, 4));
	assert v.underlinedText(0) == "link";
	const moved: FrameRows = {
		height: 2,
		scrolled: 1,
		rows: [],
		background: BLACK,
	};
	assert v.paint(moved) == 0;
	assert v.hover === null;
	assert v.underlinedText(0) == "";
	assert v.underlinedText(1) == "";
}

test "a frame planned for another grid height is not accepted, so no row lands outside the grid" {
	const v = View.open();
	v.fitRows(2);
	const old = rowsOf(2, "x");
	assert !v.accepts(old);
	v.repaintCursor(old);
	assert v.text(0) == "";
	assert v.accepts(rowsOf(1, "x")) == false;
	v.fitRows(3);
	assert v.accepts(old);
	assert v.paint(old) == 1;
}
