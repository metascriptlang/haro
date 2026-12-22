import { CellFlag, Rgb, Underline } from "../vt/vt";
import { GridLine, LineRun } from "./lines";

export const BLACK: Rgb = { r: 0, g: 0, b: 0 };
export const WHITE: Rgb = { r: 255, g: 255, b: 255 };
export const RED: Rgb = { r: 255, g: 0, b: 0 };

export function run(
	units: int32,
	fg: Rgb,
	bg: Rgb,
	underline: Underline,
): LineRun {
	return {
		units: units,
		fg: fg,
		bg: bg,
		underline: underline,
		underlineColor: null,
		flags: 0 as BitSet<CellFlag>,
	};
}

export function lineOf(text: string, runs: Vec<LineRun>): GridLine {
	return {
		text: text,
		runs: runs,
		widths: [],
		cursorCell: null,
		cursorInk: null,
	};
}
