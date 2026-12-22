import { append } from "../../pty/bytes";
import { CellRect, PaneId, TabId } from "../../workspace/tree";
import {
	HEADER_BYTES,
	MAX_PAYLOAD_BYTES,
	MessageKind,
	ProtocolError,
} from "./message";

export interface Writer {
	bytes: uint8[];
	tooDeep: boolean;
	version: uint32;
	newerThanPeer: boolean;
}

export function create(
	this typeof Writer,
	kind: MessageKind,
	version: uint32,
): Writer {
	const w: Writer = {
		bytes: [],
		tooDeep: false,
		version: version,
		newerThanPeer: false,
	};
	w.u32(0);
	w.u8(kind as uint8);
	return w;
}

export function sealed(this w: Writer): Result<uint8[], ProtocolError> {
	if (w.tooDeep) { return Result.err(ProtocolError.TreeTooDeep); }
	if (w.newerThanPeer) { return Result.err(ProtocolError.NewerThanPeer); }
	const length = w.bytes.length - HEADER_BYTES;
	if (length > MAX_PAYLOAD_BYTES) {
		return Result.err(ProtocolError.PayloadTooLarge);
	}
	const size = length as uint32;
	w.bytes[0] = ((size >> 24) & 0xff) as uint8;
	w.bytes[1] = ((size >> 16) & 0xff) as uint8;
	w.bytes[2] = ((size >> 8) & 0xff) as uint8;
	w.bytes[3] = (size & 0xff) as uint8;
	return Result.ok(w.bytes);
}

export function needsPeer(this w: Writer, since: uint32): void {
	if (w.version < since) { w.newerThanPeer = true; }
}

export function u8(this w: Writer, v: uint8): void {
	w.bytes.push(v);
}

export function u32(this w: Writer, v: uint32): void {
	w.bytes.push(((v >> 24) & 0xff) as uint8);
	w.bytes.push(((v >> 16) & 0xff) as uint8);
	w.bytes.push(((v >> 8) & 0xff) as uint8);
	w.bytes.push((v & 0xff) as uint8);
}

export function u64(this w: Writer, v: uint64): void {
	w.u32(((v >> 32) & 0xffffffff) as uint32);
	w.u32((v & 0xffffffff) as uint32);
}

export function i32(this w: Writer, v: int32): void {
	w.u32(v as uint32);
}

export function i64(this w: Writer, v: int64): void {
	w.u64(v as uint64);
}

export function f64(this w: Writer, v: float64): void {
	const bits = Buffer.alloc(8);
	bits.writeDoubleBE(v, 0);
	for (const b of bits) { w.bytes.push(b); }
}

export function flag(this w: Writer, present: boolean): void {
	w.u8(present ? 1 : 0);
}

export function blob(this w: Writer, bytes: Readonly<Span<uint8>>): void {
	w.u32(bytes.length as uint32);
	w.bytes.append(bytes);
}

export function text(this w: Writer, s: string): void {
	w.blob(s.asBytes());
}

export function texts(this w: Writer, list: string[]): void {
	w.u32(list.length as uint32);
	for (const s of list) { w.text(s); }
}

export function optionalText(this w: Writer, s: string | null): void {
	w.flag(s !== null);
	if (s !== null) { w.text(s); }
}

export function pane(this w: Writer, id: PaneId): void {
	w.i32(id as int32);
}

export function optionalPane(this w: Writer, id: PaneId | null): void {
	w.flag(id !== null);
	if (id !== null) { w.pane(id); }
}

export function tab(this w: Writer, id: TabId): void {
	w.i32(id as int32);
}

export function optionalTab(this w: Writer, id: TabId | null): void {
	w.flag(id !== null);
	if (id !== null) { w.tab(id); }
}

export function rect(this w: Writer, r: CellRect): void {
	w.i32(r.x);
	w.i32(r.y);
	w.i32(r.cols);
	w.i32(r.rows);
}
