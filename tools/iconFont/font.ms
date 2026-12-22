import { i16, u16, u32 } from "./bytes";

interface Table {
	tag: string;
	at: int32;
	length: int32;
}

export class Font {
	b: Uint8Array;
	tables: Table[] = [];

	constructor(b: Uint8Array) {
		this.b = b;
		const count = u16(b, 4);
		for (let i = 0; i < count; i++) {
			const at = 12 + i * 16;
			const tag = String.fromCharCode(b[at], b[at + 1], b[at + 2], b[at + 3]);
			this.tables.push({
				tag,
				at: u32(b, at + 8) as int32,
				length: u32(b, at + 12) as int32,
			});
		}
	}
}

function table(this f: Font, tag: string): Table {
	const t = f.tables.find((x: Table): boolean => x.tag == tag);
	if (t === undefined) {
		throw new Error(`the font has no ${tag} table`);
	}
	return t;
}

export function raw(this f: Font, tag: string): uint8[] {
	const t = f.table(tag);
	const out: uint8[] = [];
	for (let i = 0; i < t.length; i++) {
		out.push(f.b[t.at + i]);
	}
	return out;
}

function glyphCount(this f: Font): int32 {
	return u16(f.b, f.table("maxp").at + 4);
}

function glyphRange(this f: Font, gid: int32): [int32, int32] {
	const long = i16(f.b, f.table("head").at + 50) == 1;
	const loca = f.table("loca").at;
	const glyf = f.table("glyf").at;
	if (long) {
		return [
			glyf + (u32(f.b, loca + gid * 4) as int32),
			glyf + (u32(f.b, loca + gid * 4 + 4) as int32),
		];
	}
	return [
		glyf + u16(f.b, loca + gid * 2) * 2,
		glyf + u16(f.b, loca + gid * 2 + 2) * 2,
	];
}

export function glyphBytes(this f: Font, gid: int32): uint8[] {
	const [from, to] = f.glyphRange(gid);
	const out: uint8[] = [];
	for (let i = from; i < to; i++) {
		out.push(f.b[i]);
	}
	if (out.length >= 10 && i16(f.b, from) < 0) {
		throw new Error(
			`glyph ${gid} is composite, which this subset does not carry`,
		);
	}
	return out;
}

export function advance(this f: Font, gid: int32): int32 {
	const metrics = u16(f.b, f.table("hhea").at + 34);
	const hmtx = f.table("hmtx").at;
	return u16(f.b, hmtx + Math.min(gid, metrics - 1) * 4);
}

export function glyphOf(this f: Font, code: int32): int32 {
	const cmap = f.table("cmap").at;
	const count = u16(f.b, cmap + 2);
	for (let i = 0; i < count; i++) {
		const sub = cmap + (u32(f.b, cmap + 8 + i * 8) as int32);
		const format = u16(f.b, sub);
		if (format == 12) {
			const groups = u32(f.b, sub + 12) as int32;
			for (let g = 0; g < groups; g++) {
				const at = sub + 16 + g * 12;
				const first = u32(f.b, at) as int32;
				const last = u32(f.b, at + 4) as int32;
				if (code >= first && code <= last) {
					return (u32(f.b, at + 8) as int32) + code - first;
				}
			}
		} else if (format == 4) {
			const segs = u16(f.b, sub + 6) / 2;
			const ends = sub + 14;
			const starts = ends + segs * 2 + 2;
			const deltas = starts + segs * 2;
			const offsets = deltas + segs * 2;
			for (let s = 0; s < segs; s++) {
				if (code > u16(f.b, ends + s * 2) || code < u16(f.b, starts + s * 2)) {
					continue;
				}
				const offset = u16(f.b, offsets + s * 2);
				if (offset == 0) {
					return (code + i16(f.b, deltas + s * 2)) & 0xFFFF;
				}
				const g = u16(
					f.b,
					offsets + s * 2 + offset + (code - u16(f.b, starts + s * 2)) * 2,
				);
				return g == 0 ? 0 : (g + i16(f.b, deltas + s * 2)) & 0xFFFF;
			}
		}
	}
	throw new Error(`the font maps no glyph to U+${code.toString(16)}`);
}
