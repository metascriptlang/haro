import { argv, exit } from "std/process";
import { readFile, readFileBytes, writeFileBytes } from "std/fs";
import { i16 } from "./iconFont/bytes";
import { nonZero, turned } from "./iconFont/contours";
import { Font, advance, glyphBytes, glyphOf } from "./iconFont/font";
import { Glyph, Pt, decodedGlyph, glyphFrom } from "./iconFont/glyph";
import { written } from "./iconFont/sfnt";
import { Drawn, EM, drawnPath, pathsOf } from "./iconFont/svgPath";

const LUCIDE: int32[] = [
	0xE11D,
	0xE13D,
	0xE06D,
	0xE06F,
	0xE12A,
	0xE154,
	0xE181,
	0xE0E2,
	0xE1B2,
	0xE1BB,
	0xE345,
	0xE10A,
	0xE077,
	0xE226,
	0xE098,
	0xE439,
	0xE113,
	0xE11B,
	0xE046,
];
const AGENTS: [int32, string][] = [
	[0xF500, "claudecode.svg"],
	[0xF501, "codex.svg"],
	[0xF502, "pi.svg"],
];
const TERMINAL: int32 = 0xF503;
const TERMINAL_PATH =
	"M5.5 3H18.5C20.43 3 22 4.57 22 6.5V17.5C22 19.43 20.43 21 18.5 21H5.5" +
	"C3.57 21 2 19.43 2 17.5V6.5C2 4.57 3.57 3 5.5 3Z" +
	"M6.3 8.4L7.7 7L12.7 12L7.7 17L6.3 15.6L9.9 12Z" +
	"M13 15.2H18V17.2H13Z";
const SERVER: int32 = 0xF504;
const SEARCH: int32 = 0xF505;
const SEARCH_PATH =
	"M20 11A9 9 0 1 1 2 11A9 9 0 1 1 20 11ZM18 11A7 7 0 1 0 4 11A7 7 0 1 0 18 11ZM18.07 16.66L21.71 20.29A1 1 0 0 1 20.29 21.71L16.66 18.07Z";
const SPINNER: int32 = 0xE10A;
const SPINNER_FRAMES: int32 = 12;
const FIRST_FRAME: int32 = 0xF510;

function serverPaths(): string[] {
	return [2, 14].map(
		(y: int32): string =>
			`M4 ${y - 1}H20A3 3 0 0 1 23 ${y + 2}V${y + 6}A3 3 0 0 1 20 ${y + 9}H4` +
			`A3 3 0 0 1 1 ${y + 6}V${y + 2}A3 3 0 0 1 4 ${y - 1}Z` +
			`M4 ${y + 1}A1 1 0 0 0 3 ${y + 2}V${y + 6}A1 1 0 0 0 4 ${y + 7}H20` +
			`A1 1 0 0 0 21 ${y + 6}V${y + 2}A1 1 0 0 0 20 ${y + 1}Z` +
			`M6 ${y + 3}A1 1 0 1 1 6 ${y + 5}A1 1 0 1 1 6 ${y + 3}Z`,
	);
}

function svgGlyph(paths: string[]): Pt[][] {
	const d = new Drawn();
	for (const path of paths) {
		drawnPath(path, d);
	}
	return nonZero(d.contours);
}

function iconFont(lucideTtf: string, svgDir: string): uint8[] {
	const read = readFileBytes(lucideTtf);
	if (!read.ok) {
		throw new Error(`cannot read ${lucideTtf}`);
	}
	const f = new Font(read.value);
	const source = LUCIDE.map((code: int32): int32 => f.glyphOf(code));
	const kept = [
		0,
		...source
			.filter((g: int32, i: number): boolean => source.indexOf(g) == i)
			.sort((a: int32, b: int32): number => a - b),
	];
	const glyphs: Glyph[] = kept.map((gid: int32): Glyph => {
		const contours = decodedGlyph(f.glyphBytes(gid));
		return {
			bytes: f.glyphBytes(gid),
			advance: f.advance(gid),
			lsb: contours.length == 0 ? 0 : i16(new Uint8Array(f.glyphBytes(gid)), 2),
			points: contours
				.map((c: Pt[]): int32 => c.length)
				.reduce((a: int32, v: int32): int32 => a + v, 0),
			contours: contours.length,
		};
	});
	const codes: int32[] = [...LUCIDE];
	const gids: int32[] = source.map(
		(g: int32): int32 => kept.indexOf(g) as int32,
	);
	const drawn = (code: int32, contours: Pt[][]): void => {
		codes.push(code);
		gids.push(glyphs.length);
		glyphs.push(glyphFrom(contours, EM as int32));
	};
	for (const [code, name] of AGENTS) {
		const svg = readFile(`${svgDir}/${name}`);
		if (!svg.ok) {
			throw new Error(`cannot read ${svgDir}/${name}`);
		}
		drawn(code, svgGlyph(pathsOf(svg.value)));
	}
	drawn(TERMINAL, svgGlyph([TERMINAL_PATH]));
	drawn(SERVER, svgGlyph(serverPaths()));
	drawn(SEARCH, svgGlyph([SEARCH_PATH]));
	const spinner = decodedGlyph(f.glyphBytes(f.glyphOf(SPINNER)));
	for (let i = 0; i < SPINNER_FRAMES; i++) {
		drawn(
			FIRST_FRAME + i,
			turned(spinner, ((i as float64) * 360.0) / (SPINNER_FRAMES as float64)),
		);
	}
	return written(f, glyphs, codes, gids);
}

function main(): int32 {
	if (argv.length != 4) {
		console.error(
			"usage: iconFont <lucide-static/font/lucide.ttf> <icons-static-svg/icons> <out.ttf>",
		);
		return 2;
	}
	const bytes = iconFont(argv[1], argv[2]);
	const out = new Uint8Array(bytes.length);
	for (let i = 0; i < bytes.length; i++) {
		out[i] = bytes[i];
	}
	if (!writeFileBytes(argv[3], out).ok) {
		console.error(`cannot write ${argv[3]}`);
		return 1;
	}
	console.log(`${argv[3]}: ${bytes.length} bytes`);
	return 0;
}

exit(main());
