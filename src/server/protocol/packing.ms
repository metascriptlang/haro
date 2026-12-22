import {
	CompressFormat,
	InflateStream,
	createInflate,
	inflateFeed,
	inflateFinish,
} from "std/compress/inflate";
import { deflateRaw } from "std/compress/deflate";
import { append } from "../../pty/bytes";
import { HEADER_BYTES, MAX_PAYLOAD_BYTES, ProtocolError } from "./message";
import { bigEndian } from "./reader";
import { PROTOCOL_VERSION } from "./version";
import { Writer, u32, u8 } from "./writer";

export const PACK_AT_BYTES: int32 = 4 * 1024;
export const PACKED: uint8 = 0x80;
const PACKED_LENGTH_BYTES: int32 = 4;
const PACK_LEVEL: int32 = 1;
const INFLATE_STEP_BYTES: int32 = 16 * 1024;

export function packed(frame: uint8[]): uint8[] {
	const length = frame.length - HEADER_BYTES;
	if (length < PACK_AT_BYTES) {
		return frame;
	}
	const squeezed = deflateRaw(
		frame[HEADER_BYTES .. frame.length].slice(),
		PACK_LEVEL,
	);
	if (!squeezed.ok || squeezed.value.length + PACKED_LENGTH_BYTES >= length) {
		return frame;
	}
	const size = squeezed.value.length + PACKED_LENGTH_BYTES;
	const w: Writer = {
		bytes: [],
		tooDeep: false,
		version: PROTOCOL_VERSION,
		newerThanPeer: false,
	};
	w.u32(size as uint32);
	w.u8(frame[4] | PACKED);
	w.u32(length as uint32);
	w.bytes.append(squeezed.value);
	return w.bytes;
}

function abandoned(stream: InflateStream): ProtocolError {
	const _freed = inflateFinish(stream);
	return ProtocolError.BadPacking;
}

export function unpacked(
	bytes: uint8[],
	start: int32,
	end: int32,
): Result<uint8[], ProtocolError> {
	if (end - start < PACKED_LENGTH_BYTES) {
		return Result.err(ProtocolError.PayloadTruncated);
	}
	const length = bigEndian(bytes, start);
	if ((length as int64) > (MAX_PAYLOAD_BYTES as int64)) {
		return Result.err(ProtocolError.PayloadTooLarge);
	}
	const stream = createInflate(CompressFormat.Deflate);
	const out: uint8[] = [];
	let at = start + PACKED_LENGTH_BYTES;
	while (at < end) {
		const step = Math.min(end, at + INFLATE_STEP_BYTES);
		const got = inflateFeed(stream, bytes[at..step].slice());
		if (!got.ok) { return Result.err(ProtocolError.BadPacking); }
		out.append(got.value);
		if ((out.length as int64) > (length as int64)) {
			return Result.err(abandoned(stream));
		}
		at = step;
	}
	const tail = inflateFinish(stream);
	if (!tail.ok) { return Result.err(ProtocolError.BadPacking); }
	out.append(tail.value);
	if ((out.length as int64) != (length as int64)) {
		return Result.err(ProtocolError.BadPacking);
	}
	return Result.ok(out);
}
