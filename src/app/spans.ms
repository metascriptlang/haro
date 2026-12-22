import { TextSpan } from "../../../neon/src/render/hostTypes";
import {
	Style,
	TextDecorationLine,
	TextDecorationStyle,
} from "../../../neon/src/render/style";
import { GridLine, LineRun } from "../grid/lines";
import { CellFlag, Rgb, Underline } from "../vt/vt";
import { hexOf } from "./colorText";

export const STYLE_CACHE_LIMIT = 8192;

struct StyleCache<K> {
	recent: Map<K, Style>;
	older: Map<K, Style>;
}

export interface Styles {
	looks: StyleCache<uint64>;
	tinted: StyleCache<string>;
}

export function empty(this typeof Styles): Styles {
	return {
		looks: {
			recent: new Map<uint64, Style>(),
			older: new Map<uint64, Style>(),
		},
		tinted: {
			recent: new Map<string, Style>(),
			older: new Map<string, Style>(),
		},
	};
}

function decorationOf(this run: LineRun): TextDecorationLine {
	const under = run.underline != Underline.None;
	const through = run.flags.has(CellFlag.Strikethrough);
	if (run.flags.has(CellFlag.Overline)) {
		if (under && through) { return "underline overline line-through"; }
		if (under) { return "underline overline"; }
		if (through) { return "overline line-through"; }
		return "overline";
	}
	if (under && through) { return "underline line-through"; }
	if (under) { return "underline"; }
	if (through) { return "line-through"; }
	return "none";
}

function lineStyleOf(underline: Underline): TextDecorationStyle {
	return match (underline) {
		Underline.None | Underline.Single => "solid",
		Underline.Double => "double",
		Underline.Curly => "wavy",
		Underline.Dotted => "dotted",
		Underline.Dashed => "dashed",
	};
}

function lineTint(this run: LineRun): Rgb | null {
	return run.underline != Underline.None ? run.underlineColor : null;
}

function styleFor(run: LineRun, background: Rgb): Style {
	const style: Style = {
		color: run.fg.hexOf(),
		textDecorationLine: run.decorationOf(),
		textDecorationStyle: lineStyleOf(run.underline),
		fontWeight: run.flags.has(CellFlag.Bold) ? "bold" : "normal",
		fontStyle: run.flags.has(CellFlag.Italic) ? "italic" : "normal",
	};
	if (run.bg != background) { style.backgroundColor = run.bg.hexOf(); }
	const tint = run.lineTint();
	if (tint !== null) { style.textDecorationColor = tint.hexOf(); }
	return style;
}

function styled<K>(
	this ref cache: StyleCache<K>,
	key: K,
	run: LineRun,
	background: Rgb,
): Style {
	const known = cache.recent.get(key);
	if (known !== null) { return known; }
	const kept = cache.older.get(key);
	if (kept !== null) {
		cache.recent.set(key, kept);
		return kept;
	}
	const style = styleFor(run, background);
	if (cache.recent.size >= STYLE_CACHE_LIMIT) {
		cache.older = cache.recent;
		cache.recent = new Map<K, Style>();
	}
	cache.recent.set(key, style);
	return style;
}

const PLAIN_BG: uint64 = (1 as uint64) << 24;
const FLAGS_BITS: uint64 = 9;
const FG_SHIFT: uint64 = FLAGS_BITS + 3;
const BG_SHIFT: uint64 = FG_SHIFT + 24;

function rgbBits(this c: Rgb): uint64 {
	return ((c.r as uint64) << 16) | ((c.g as uint64) << 8) | (c.b as uint64);
}

function lookBits(this run: LineRun, background: Rgb): uint64 {
	const bg = run.bg == background ? PLAIN_BG : run.bg.rgbBits();
	const flags = (run.flags as uint32) as uint64;
	return (bg << BG_SHIFT) |
		(run.fg.rgbBits() << FG_SHIFT) |
		((run.underline as uint64) << FLAGS_BITS) |
		flags;
}

function styleOf(this styles: Styles, run: LineRun, background: Rgb): Style {
	const look = run.lookBits(background);
	const tint = run.lineTint();
	if (tint === null) { return styles.looks.styled(look, run, background); }
	const key = `${look}${tint.hexOf()}`;
	return styles.tinted.styled(key, run, background);
}

export function spansOf(
	this styles: Styles,
	l: GridLine,
	background: Rgb,
): TextSpan[] {
	if (l.runs.length == 1) {
		return [{ text: l.text, style: styles.styleOf(l.runs[0], background) }];
	}
	let spans: TextSpan[] = [];
	const text = l.text;
	const bytes = text.asBytes();
	let at = 0;
	for (const run of l.runs) {
		const from = at;
		let units = 0;
		while (units < run.units && at < bytes.length) {
			const lead = bytes[at];
			const width = lead < 0x80 ? 1 : lead < 0xE0 ? 2 : lead < 0xF0 ? 3 : 4;
			units += width == 4 ? 2 : 1;
			at += width;
		}
		spans.push({
			text: text.byteSlice(from, at),
			style: styles.styleOf(run, background),
		});
	}
	return spans;
}
