import { CHROME_FONT_FAMILY } from "../../theme";
when (c && voidColourEmoji) {
	import {
		ColourGlyph, colourTileBox, hasColourTables,
	} from "../../../../../void/src/void2d/face";
}
when (c) {
	import { familyFont } from "../../../../../neon/src/platform/void/host";
	import { glyphInkBox } from "../../../../../void/src/void2d/face";
	import {
		Align, NO_GLYPH, PLAIN_LINES, TextStyle, Truncate, shapeText, wrapText,
	} from "../../../../../void/src/void2d/textLayout";
}

// A views.ms guest runs on the Raiser, which has no font shaping; its chrome
// text centres by its box.
when (c) {
	const INK_SAMPLE_SCALE: float32 = 16.0;

	export function inkCentre(
		text: string,
		size: float32,
		width: float64,
	): [float64, float64] | null {
		const font = familyFont(CHROME_FONT_FAMILY, 400, false);
		if (!font.ok) {
			throw new Error(`chrome ink font: ${font.error.toString()}`);
		}
		const style: TextStyle = {
			font: font.value, size, maxWidth: width as float32, align: Align.Left,
		};
		const shaped = shapeText(text, style, [], []);
		if (!shaped.ok) {
			throw new Error(`chrome ink glyph: ${shaped.error.toString()}`);
		}
		const laid = wrapText(shaped.value, style,
			{ ...PLAIN_LINES, truncate: Truncate.End });
		let left: float32 = 1e30;
		let top: float32 = 1e30;
		let right: float32 = -1e30;
		let bottom: float32 = -1e30;
		for (const glyph of laid.glyphs) {
			if (glyph.glyph == NO_GLYPH) { continue; }
			let [l, t, r, b] = glyphInkBox(glyph.face, glyph.glyph,
				glyph.size * INK_SAMPLE_SCALE);
			when (voidColourEmoji) {
				if (hasColourTables(glyph.face)) {
					const box = colourTileBox(glyph.face, glyph.glyph, glyph.size);
					if (box.glyph == ColourGlyph.Present) {
						l = (box.left as float32) * INK_SAMPLE_SCALE;
						t = (box.top as float32) * INK_SAMPLE_SCALE;
						r = (box.right as float32) * INK_SAMPLE_SCALE;
						b = (box.bottom as float32) * INK_SAMPLE_SCALE;
					}
				}
			}
			if (l >= r || t >= b) { continue; }
			const x = glyph.x + glyph.offsetX;
			const y = laid.lines[glyph.line].baseline + glyph.offsetY;
			left = Math.min(left, x + l / INK_SAMPLE_SCALE) as float32;
			top = Math.min(top, y + t / INK_SAMPLE_SCALE) as float32;
			right = Math.max(right, x + r / INK_SAMPLE_SCALE) as float32;
			bottom = Math.max(bottom, y + b / INK_SAMPLE_SCALE) as float32;
		}
		return left > right ? null : [(left + right) / 2, (top + bottom) / 2];
	}
} else {
	export function inkCentre(
		text: string,
		size: float32,
		width: float64,
	): [float64, float64] | null {
		return null;
	}
}
