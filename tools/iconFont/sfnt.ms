import { Out, pad4, put16, put32, put8, putAll } from "./bytes";
import { Font, raw } from "./font";
import { Glyph } from "./glyph";

function checksum(b: uint8[]): int64 {
	let sum: int64 = 0;
	for (let i = 0; i < b.length; i += 4) {
		const at = (k: int32): int64 => (k < b.length ? (b[k] as int64) : 0);
		const word =
			(at(i) << 24) | (at(i + 1) << 16) | (at(i + 2) << 8) | at(i + 3);
		sum = (sum + word) & 0xFFFFFFFF;
	}
	return sum;
}

function cmapFormat4(codes: int32[], gids: int32[]): uint8[] {
	const order = codes
		.map((c: int32, i: number): int32 => i as int32)
		.sort((a: int32, b: int32): number => codes[a] - codes[b]);
	const segs = order.length + 1;
	const o = new Out();
	o.put16(4);
	o.put16(0);
	o.put16(0);
	o.put16(segs * 2);
	let power = 1;
	let log = 0;
	while (power * 2 <= segs) {
		power *= 2;
		log++;
	}
	o.put16(power * 2);
	o.put16(log);
	o.put16(segs * 2 - power * 2);
	for (const i of order) {
		o.put16(codes[i]);
	}
	o.put16(0xFFFF);
	o.put16(0);
	for (const i of order) {
		o.put16(codes[i]);
	}
	o.put16(0xFFFF);
	for (const i of order) {
		o.put16((gids[i] - codes[i]) & 0xFFFF);
	}
	o.put16(1);
	for (let s = 0; s < segs; s++) {
		o.put16(0);
	}
	const length = o.bytes.length;
	o.bytes[2] = ((length >> 8) & 0xFF) as uint8;
	o.bytes[3] = (length & 0xFF) as uint8;
	const cmap = new Out();
	cmap.put16(0);
	cmap.put16(2);
	cmap.put16(0);
	cmap.put16(3);
	cmap.put32(20);
	cmap.put16(3);
	cmap.put16(1);
	cmap.put32(20);
	cmap.putAll(o.bytes);
	return cmap.bytes;
}

export function written(
	f: Font,
	glyphs: Glyph[],
	codes: int32[],
	gids: int32[],
): uint8[] {
	const glyf = new Out();
	const loca = new Out();
	for (const g of glyphs) {
		loca.put32(glyf.bytes.length);
		glyf.putAll(g.bytes);
		glyf.pad4();
	}
	loca.put32(glyf.bytes.length);
	const hmtx = new Out();
	for (const g of glyphs) {
		hmtx.put16(g.advance);
		hmtx.put16(g.lsb & 0xFFFF);
	}
	const head = f.raw("head");
	head[8] = 0;
	head[9] = 0;
	head[10] = 0;
	head[11] = 0;
	head[50] = 0;
	head[51] = 1;
	const hhea = f.raw("hhea");
	hhea[34] = ((glyphs.length >> 8) & 0xFF) as uint8;
	hhea[35] = (glyphs.length & 0xFF) as uint8;
	const maxp = f.raw("maxp");
	maxp[4] = ((glyphs.length >> 8) & 0xFF) as uint8;
	maxp[5] = (glyphs.length & 0xFF) as uint8;
	if (maxp.length >= 10) {
		const points = glyphs
			.map((g: Glyph): int32 => g.points)
			.reduce((a: int32, v: int32): int32 => Math.max(a, v), 0);
		const contours = glyphs
			.map((g: Glyph): int32 => g.contours)
			.reduce((a: int32, v: int32): int32 => Math.max(a, v), 0);
		maxp[6] = ((points >> 8) & 0xFF) as uint8;
		maxp[7] = (points & 0xFF) as uint8;
		maxp[8] = ((contours >> 8) & 0xFF) as uint8;
		maxp[9] = (contours & 0xFF) as uint8;
	}
	const post = f.raw("post").slice(0, 32);
	post[0] = 0;
	post[1] = 3;
	post[2] = 0;
	post[3] = 0;
	const tables: [string, uint8[]][] = [
		["OS/2", f.raw("OS/2")],
		["cmap", cmapFormat4(codes, gids)],
		["glyf", glyf.bytes],
		["head", head],
		["hhea", hhea],
		["hmtx", hmtx.bytes],
		["loca", loca.bytes],
		["maxp", maxp],
		["name", f.raw("name")],
		["post", post],
	];
	const o = new Out();
	o.put32(0x00010000);
	o.put16(tables.length);
	let power = 1;
	let log = 0;
	while (power * 2 <= tables.length) {
		power *= 2;
		log++;
	}
	o.put16(power * 16);
	o.put16(log);
	o.put16(tables.length * 16 - power * 16);
	let offset = 12 + tables.length * 16;
	let headAt = 0;
	for (const [tag, bytes] of tables) {
		for (let k = 0; k < 4; k++) {
			o.put8(tag.charCodeAt(k));
		}
		o.put32(checksum(bytes));
		o.put32(offset);
		o.put32(bytes.length);
		if (tag == "head") {
			headAt = offset;
		}
		offset += (bytes.length + 3) & ~3;
	}
	for (const [_tag, bytes] of tables) {
		o.putAll(bytes);
		o.pad4();
	}
	const adjustment = (0xB1B0AFBA - checksum(o.bytes)) & 0xFFFFFFFF;
	o.bytes[headAt + 8] = ((adjustment >> 24) & 0xFF) as uint8;
	o.bytes[headAt + 9] = ((adjustment >> 16) & 0xFF) as uint8;
	o.bytes[headAt + 10] = ((adjustment >> 8) & 0xFF) as uint8;
	o.bytes[headAt + 11] = (adjustment & 0xFF) as uint8;
	return o.bytes;
}
