import { CellRect, PaneId, TabId } from "../../workspace/tree";
import { ProtocolError } from "./message";

export interface Reader {
	bytes: uint8[];
	at: int32;
	end: int32;
	version: uint32;
}

export function memberOf<T>(
	table: T[],
	value: uint8,
	unknown: ProtocolError,
): Result<T, ProtocolError> {
	if ((value as int32) >= table.length) { return Result.err(unknown); }
	return Result.ok(table[value as int32]);
}

export function take(
	this r: Reader,
	count: int32,
): Result<int32, ProtocolError> {
	if (count < 0 || r.end - r.at < count) {
		return Result.err(ProtocolError.PayloadTruncated);
	}
	const at = r.at;
	r.at += count;
	return Result.ok(at);
}

export function u8(this r: Reader): Result<uint8, ProtocolError> {
	const at = try r.take(1);
	return Result.ok(r.bytes[at]);
}

export function bigEndian(bytes: uint8[], at: int32): uint32 {
	return (bytes[at] as uint32) << 24 |
		(bytes[at + 1] as uint32) << 16 |
		(bytes[at + 2] as uint32) << 8 |
		bytes[at + 3] as uint32;
}

export function u32(this r: Reader): Result<uint32, ProtocolError> {
	const at = try r.take(4);
	return Result.ok(bigEndian(r.bytes, at));
}

export function u64(this r: Reader): Result<uint64, ProtocolError> {
	const high = try r.u32();
	const low = try r.u32();
	return Result.ok((high as uint64) << 32 | low as uint64);
}

export function i32(this r: Reader): Result<int32, ProtocolError> {
	const v = try r.u32();
	if (v < 0x80000000) { return Result.ok(v as int32); }
	return Result.ok(-((~v) as int32) - 1);
}

export function i64(this r: Reader): Result<int64, ProtocolError> {
	const v = try r.u64();
	if (v < 0x8000000000000000) { return Result.ok(v as int64); }
	return Result.ok(-((~v) as int64) - 1);
}

export function f64(this r: Reader): Result<float64, ProtocolError> {
	const at = try r.take(8);
	const bits = Buffer.from(r.bytes[at..at + 8]);
	return Result.ok(bits.readDoubleBE(0));
}

export function flag(this r: Reader): Result<boolean, ProtocolError> {
	const v = try r.u8();
	if (v > 1) { return Result.err(ProtocolError.BadPresenceTag); }
	return Result.ok(v == 1);
}

export function count(this r: Reader): Result<int32, ProtocolError> {
	const n = try r.u32();
	if ((n as int64) > ((r.end - r.at) as int64)) {
		return Result.err(ProtocolError.PayloadTruncated);
	}
	return Result.ok(n as int32);
}

export function blob(this r: Reader): Result<uint8[], ProtocolError> {
	const n = try r.count();
	const at = try r.take(n);
	return Result.ok(r.bytes[at..at + n].slice());
}

export function text(this r: Reader): Result<string, ProtocolError> {
	const bytes = Buffer.from(try r.blob());
	if (!Buffer.isUtf8(bytes)) {
		return Result.err(ProtocolError.MalformedText);
	}
	return Result.ok(bytes.toString());
}

export function texts(this r: Reader): Result<string[], ProtocolError> {
	const n = try r.count();
	const out: string[] = [];
	for (let i: int32 = 0; i < n; i++) { out.push(try r.text()); }
	return Result.ok(out);
}

export function optionalText(
	this r: Reader,
): Result<string | null, ProtocolError> {
	if (!(try r.flag())) {
		return Result.ok(null);
	}
	return Result.ok(try r.text());
}

export function pane(this r: Reader): Result<PaneId, ProtocolError> {
	return Result.ok((try r.i32()) as PaneId);
}

export function optionalPane(
	this r: Reader,
): Result<PaneId | null, ProtocolError> {
	if (!(try r.flag())) {
		return Result.ok(null);
	}
	return Result.ok(try r.pane());
}

export function tab(this r: Reader): Result<TabId, ProtocolError> {
	return Result.ok((try r.i32()) as TabId);
}

export function optionalTab(
	this r: Reader,
): Result<TabId | null, ProtocolError> {
	if (!(try r.flag())) {
		return Result.ok(null);
	}
	return Result.ok(try r.tab());
}

export function rect(this r: Reader): Result<CellRect, ProtocolError> {
	const x = try r.i32();
	const y = try r.i32();
	const cols = try r.i32();
	const rows = try r.i32();
	return Result.ok({ x: x, y: y, cols: cols, rows: rows });
}
