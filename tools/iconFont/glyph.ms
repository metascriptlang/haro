import { Out, i16, put16, put8, u16 } from "./bytes";

export interface Pt {
	x: float64;
	y: float64;
	on: boolean;
}

export function decodedGlyph(b: uint8[]): Pt[][] {
	if (b.length == 0) {
		return [];
	}
	const g = new Uint8Array(b.length);
	for (let i = 0; i < b.length; i++) {
		g[i] = b[i];
	}
	const contours = i16(g, 0);
	const ends: int32[] = [];
	for (let c = 0; c < contours; c++) {
		ends.push(u16(g, 10 + c * 2));
	}
	const total = ends[ends.length - 1] + 1;
	let at = 10 + contours * 2;
	at += 2 + u16(g, at);
	const flags: int32[] = [];
	while (flags.length < total) {
		const flag = g[at++];
		flags.push(flag);
		if ((flag & 8) != 0) {
			const repeat = g[at++];
			for (let r = 0; r < repeat; r++) {
				flags.push(flag);
			}
		}
	}
	const xs: int32[] = [];
	let x = 0;
	for (const flag of flags) {
		if ((flag & 2) != 0) {
			const d = g[at++] as int32;
			x += (flag & 16) != 0 ? d : -d;
		} else if ((flag & 16) == 0) {
			x += i16(g, at);
			at += 2;
		}
		xs.push(x);
	}
	const out: Pt[][] = [];
	let y = 0;
	let current: Pt[] = [];
	for (let i = 0; i < total; i++) {
		const flag = flags[i];
		if ((flag & 4) != 0) {
			const d = g[at++] as int32;
			y += (flag & 32) != 0 ? d : -d;
		} else if ((flag & 32) == 0) {
			y += i16(g, at);
			at += 2;
		}
		current.push({ x: xs[i], y, on: (flag & 1) != 0 });
		if (i == ends[out.length]) {
			out.push(current);
			current = [];
		}
	}
	return out;
}

function otRound(v: float64): int32 {
	return Math.floor(v + 0.5) as int32;
}

interface Box {
	xMin: int32;
	yMin: int32;
	xMax: int32;
	yMax: int32;
}

function encodedGlyph(contours: Pt[][]): [uint8[], Box] {
	const pts: Pt[] = [];
	const ends: int32[] = [];
	for (const c of contours) {
		for (const p of c) {
			pts.push({ x: otRound(p.x), y: otRound(p.y), on: p.on });
		}
		ends.push(pts.length - 1);
	}
	const box: Box = { xMin: 0, yMin: 0, xMax: 0, yMax: 0 };
	if (pts.length == 0) {
		return [[], box];
	}
	box.xMin = pts
		.map((p: Pt): int32 => p.x as int32)
		.reduce((a: int32, v: int32): int32 => Math.min(a, v));
	box.xMax = pts
		.map((p: Pt): int32 => p.x as int32)
		.reduce((a: int32, v: int32): int32 => Math.max(a, v));
	box.yMin = pts
		.map((p: Pt): int32 => p.y as int32)
		.reduce((a: int32, v: int32): int32 => Math.min(a, v));
	box.yMax = pts
		.map((p: Pt): int32 => p.y as int32)
		.reduce((a: int32, v: int32): int32 => Math.max(a, v));
	const o = new Out();
	o.put16(contours.length);
	o.put16(box.xMin);
	o.put16(box.yMin);
	o.put16(box.xMax);
	o.put16(box.yMax);
	for (const e of ends) {
		o.put16(e);
	}
	o.put16(0);
	for (const p of pts) {
		o.put8(p.on ? 1 : 0);
	}
	let last = 0;
	for (const p of pts) {
		o.put16(((p.x as int32) - last) & 0xFFFF);
		last = p.x as int32;
	}
	last = 0;
	for (const p of pts) {
		o.put16(((p.y as int32) - last) & 0xFFFF);
		last = p.y as int32;
	}
	return [o.bytes, box];
}

export interface Glyph {
	bytes: uint8[];
	advance: int32;
	lsb: int32;
	points: int32;
	contours: int32;
}

export function glyphFrom(contours: Pt[][], advance: int32): Glyph {
	const [bytes, box] = encodedGlyph(contours);
	const points = contours
		.map((c: Pt[]): int32 => c.length)
		.reduce((a: int32, v: int32): int32 => a + v, 0);
	return { bytes, advance, lsb: box.xMin, points, contours: contours.length };
}
