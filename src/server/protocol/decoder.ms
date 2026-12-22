import {
	HEADER_BYTES,
	MAX_PAYLOAD_BYTES,
	Message,
	MessageKind,
	ProtocolError,
} from "./message";
import { PACKED, unpacked } from "./packing";
import { append } from "../../pty/bytes";
import { message } from "./readMessage";
import { Reader, bigEndian, memberOf } from "./reader";
import { PROTOCOL_VERSION, spoken } from "./version";

export const MESSAGE_KINDS: MessageKind[] = [
	MessageKind.Hello,
	MessageKind.Welcome,
	MessageKind.Attach,
	MessageKind.Layout,
	MessageKind.Screen,
	MessageKind.Command,
	MessageKind.Event,
	MessageKind.Input,
	MessageKind.Output,
	MessageKind.Fit,
	MessageKind.Exited,
	MessageKind.Failed,
	MessageKind.AskBusy,
	MessageKind.Busy,
	MessageKind.Refused,
	MessageKind.Bye,
	MessageKind.Stop,
	MessageKind.AskStatus,
	MessageKind.Status,
	MessageKind.Ping,
	MessageKind.Pong,
	MessageKind.Proxied,
	MessageKind.Unseen,
	MessageKind.Looked,
	MessageKind.Agent,
	MessageKind.Sync,
	MessageKind.Restart,
	MessageKind.Pause,
	MessageKind.Paused,
	MessageKind.Resume,
	MessageKind.AskForeground,
	MessageKind.Foreground,
];

export interface Decoder {
	pending: uint8[];
	failed: ProtocolError | null;
	version: uint32;
}

export function create(this typeof Decoder): Decoder {
	return { pending: [], failed: null, version: PROTOCOL_VERSION };
}

function frame(
	bytes: uint8[],
	at: int32,
	out: Message[],
	d: Decoder,
): Result<int32, ProtocolError> {
	if (bytes.length - at < HEADER_BYTES) { return Result.ok(at); }
	const size = bigEndian(bytes, at);
	if ((size as int64) > (MAX_PAYLOAD_BYTES as int64)) {
		return Result.err(ProtocolError.PayloadTooLarge);
	}
	const kind = try memberOf(
		MESSAGE_KINDS,
		bytes[at + 4] & ~PACKED,
		ProtocolError.UnknownMessageType,
	);
	const start = at + HEADER_BYTES;
	const end = start + (size as int32);
	if (bytes.length < end) { return Result.ok(at); }
	let r: Reader = { bytes: bytes, at: start, end: end, version: d.version };
	if ((bytes[at + 4] & PACKED) != 0) {
		const payload = try unpacked(bytes, start, end);
		r = { bytes: payload, at: 0, end: payload.length, version: d.version };
	}
	const m = try r.message(kind);
	if (r.at != r.end) { return Result.err(ProtocolError.TrailingBytes); }
	out.push(m);
	if (m.kind == MessageKind.Hello && spoken(m.version)) {
		d.version = m.version;
	}
	if (m.kind == MessageKind.Welcome && spoken(m.version)) {
		d.version = m.version;
	}
	return Result.ok(end);
}

function drain(
	bytes: uint8[],
	out: Message[],
	d: Decoder,
): Result<int32, ProtocolError> {
	let at: int32 = 0;
	while (true) {
		const next = try frame(bytes, at, out, d);
		if (next == at) { return Result.ok(at); }
		at = next;
	}
}

export function push(
	this d: Decoder,
	chunk: uint8[],
): Result<Message[], ProtocolError> {
	const failed = d.failed;
	if (failed !== null) { return Result.err(failed); }
	const held = d.pending.length > 0;
	if (held) { d.pending.append(chunk); }
	const bytes = held ? d.pending : chunk;
	const out: Message[] = [];
	const drained = drain(bytes, out, d);
	if (!drained.ok) {
		d.failed = drained.error;
		return Result.err(drained.error);
	}
	if (drained.value == bytes.length) {
		d.pending = [];
	} else if (!held || drained.value > 0) {
		d.pending = bytes[drained.value..bytes.length].slice();
	}
	return Result.ok(out);
}
