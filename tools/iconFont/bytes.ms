export function u16(b: Uint8Array, at: int32): int32 {
	return ((b[at] as int32) << 8) | (b[at + 1] as int32);
}
export function i16(b: Uint8Array, at: int32): int32 {
	const v = u16(b, at);
	return v >= 0x8000 ? v - 0x10000 : v;
}
export function u32(b: Uint8Array, at: int32): int64 {
	return (u16(b, at) as int64) * 65536 + (u16(b, at + 2) as int64);
}

export class Out {
	bytes: uint8[] = [];
}

export function put8(this o: Out, v: int32): void {
	o.bytes.push((v & 0xFF) as uint8);
}
export function put16(this o: Out, v: int32): void {
	o.put8(v >> 8);
	o.put8(v);
}
export function put32(this o: Out, v: int64): void {
	o.put16(((v >> 16) & 0xFFFF) as int32);
	o.put16((v & 0xFFFF) as int32);
}
export function putAll(this o: Out, b: uint8[]): void {
	for (const x of b) {
		o.bytes.push(x);
	}
}
export function pad4(this o: Out): void {
	while (o.bytes.length % 4 != 0) {
		o.put8(0);
	}
}
