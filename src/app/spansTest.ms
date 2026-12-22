import { TextSpan } from "../../../neon/src/render/hostTypes";
import { BLACK, RED, WHITE, lineOf, run } from "../grid/lineRig";
import { LineRun } from "../grid/lines";
import { CellFlag, Rgb, Underline } from "../vt/vt";
import { hexOf } from "./colorText";
import { STYLE_CACHE_LIMIT, Styles, empty, spansOf } from "./spans";

test "each run becomes a span over its own text, sharing one style per look" {
	const styles = Styles.empty();
	const l = lineOf("ab cd", [
		run(2, RED, BLACK, Underline.None),
		run(1, WHITE, BLACK, Underline.None),
		run(2, RED, BLACK, Underline.None),
	]);
	const spans = spansOf(styles, l, BLACK);
	assert spans.length == 3;
	assert spans[0].text == "ab" && spans[1].text == " " && spans[2].text == "cd";
	assert spans[0].style === spans[2].style;
	assert styles.looks.recent.size == 2;
}

test "a line of one run is one span holding the whole text, wide characters included" {
	const styles = Styles.empty();
	const l = lineOf("h\u00e9llo \u{1F600}", [
		run(8, WHITE, BLACK, Underline.None),
	]);
	const spans = spansOf(styles, l, BLACK);
	assert spans.length == 1;
	assert spans[0].text == l.text;
}

test "truecolour output that never repeats a look keeps the style cache bounded" {
	const styles = Styles.empty();
	for (let i = 0; i < STYLE_CACHE_LIMIT * 3; i++) {
		const fg: Rgb = {
			r: (i & 255) as uint8,
			g: ((i >> 8) & 255) as uint8,
			b: 7,
		};
		const l = lineOf("x", [run(1, fg, BLACK, Underline.None)]);
		const spans = spansOf(styles, l, BLACK);
		assert spans[0].style!.color == hexOf(fg);
	}
	assert styles.looks.recent.size <= STYLE_CACHE_LIMIT;
}

test "a screenful of truecolour looks wider than one cache generation keeps its styles across repaints" {
	const styles = Styles.empty();
	const looks = STYLE_CACHE_LIMIT + STYLE_CACHE_LIMIT / 2;
	let first: TextSpan[] = [];
	for (let pass = 0; pass < 3; pass++) {
		for (let i = 0; i < looks; i++) {
			const fg: Rgb = {
				r: (i & 255) as uint8,
				g: ((i >> 8) & 255) as uint8,
				b: 7,
			};
			const l = lineOf("x", [run(1, fg, BLACK, Underline.None)]);
			const spans = spansOf(styles, l, BLACK);
			if (pass == 0) { first.push(spans[0]); }
			else { assert spans[0].style === first[i].style; }
		}
	}
}

test "a background differs from the terminal's only where a run says so" {
	const styles = Styles.empty();
	const l = lineOf("xy", [
		run(1, WHITE, BLACK, Underline.Curly),
		run(1, WHITE, RED, Underline.None),
	]);
	const spans = spansOf(styles, l, BLACK);
	assert spans[0].style!.backgroundColor === undefined;
	assert spans[0].style!.textDecorationLine == "underline";
	assert spans[1].style!.backgroundColor == "#ff0000";
	assert spans[1].style!.color == "#ffffff";
}

test "an underline colour tints the line, and only while the run is underlined" {
	const styles = Styles.empty();
	const curly: LineRun = {
		...run(1, WHITE, BLACK, Underline.Curly),
		underlineColor: RED,
	};
	const plain: LineRun = {
		...run(1, WHITE, BLACK, Underline.None),
		underlineColor: RED,
	};
	const white: LineRun = { ...curly, underlineColor: WHITE };
	const l = lineOf("xyzw", [curly, plain, white, curly]);
	const spans = spansOf(styles, l, BLACK);
	assert spans[0].style!.textDecorationColor == "#ff0000";
	assert spans[0].style!.color == "#ffffff";
	assert spans[1].style!.textDecorationColor === undefined;
	assert spans[2].style!.textDecorationColor == "#ffffff";
	assert spans[0].style === spans[3].style;
}

test "each underline style and an overline reach the span's decoration" {
	const styles = Styles.empty();
	const overline = (0 as BitSet<CellFlag>).incl(CellFlag.Overline);
	const over: LineRun = {
		...run(1, WHITE, BLACK, Underline.None),
		flags: overline,
	};
	const all: LineRun = {
		...run(1, WHITE, BLACK, Underline.Double),
		flags: CellFlag.Overline | CellFlag.Strikethrough,
	};
	const l = lineOf("abcdefg", [
		run(1, WHITE, BLACK, Underline.Single),
		run(1, WHITE, BLACK, Underline.Double),
		run(1, WHITE, BLACK, Underline.Curly),
		run(1, WHITE, BLACK, Underline.Dotted),
		run(1, WHITE, BLACK, Underline.Dashed),
		over,
		all,
	]);
	const spans = spansOf(styles, l, BLACK);
	assert spans[0].style!.textDecorationStyle == "solid";
	assert spans[1].style!.textDecorationStyle == "double";
	assert spans[2].style!.textDecorationStyle == "wavy";
	assert spans[3].style!.textDecorationStyle == "dotted";
	assert spans[4].style!.textDecorationStyle == "dashed";
	assert spans[4].style!.textDecorationLine == "underline";
	assert spans[5].style!.textDecorationLine == "overline";
	assert spans[6].style!.textDecorationLine ==
		"underline overline line-through";
}

test "each span is its run's own text, whatever the width of its characters" {
	const styles = Styles.empty();
	const l = lineOf("a中😀é─b", [
		run(1, WHITE, BLACK, Underline.None),
		run(1, RED, BLACK, Underline.None),
		run(2, WHITE, BLACK, Underline.None),
		run(2, RED, BLACK, Underline.None),
		run(1, WHITE, BLACK, Underline.None),
	]);
	let texts: string[] = [];
	for (const span of spansOf(styles, l, BLACK)) { texts.push(span.text); }
	assert texts.join("|") == "a|中|😀|é─|b", texts.join("|");
}

test "an underline never shares a cached style with a foreground one bit away" {
	const styles = Styles.empty();
	const near: Rgb = { r: 0, g: 0, b: 1 };
	const l = lineOf("xy", [
		run(1, BLACK, WHITE, Underline.Single),
		run(1, near, WHITE, Underline.None),
	]);
	const spans = spansOf(styles, l, BLACK);
	assert spans[1].style!.textDecorationLine == "none";
	assert spans[1].style!.color == "#000001";
}
