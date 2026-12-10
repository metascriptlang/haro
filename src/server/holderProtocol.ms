import { append } from "../pty/bytes";

export const HOLDER_VERSION: uint32 = 1;
export const HOLDER_HEADER_BYTES: int32 = 9;
export const HOLDER_MAX_PAYLOAD: int32 = 16 * 1024 * 1024;

export const KIND_HELLO: uint8 = 1;
export const KIND_SPAWN: uint8 = 2;
export const KIND_INPUT: uint8 = 3;
export const KIND_RESIZE: uint8 = 4;
export const KIND_SIGNAL: uint8 = 5;
export const KIND_RELEASE: uint8 = 6;
export const KIND_GOODBYE: uint8 = 7;
export const KIND_FOREGROUND: uint8 = 8;
export const KIND_DRAIN: uint8 = 9;
export const KIND_WELCOME: uint8 = 101;
export const KIND_TAIL: uint8 = 102;
export const KIND_OUTPUT: uint8 = 103;
export const KIND_SPAWNED: uint8 = 104;
export const KIND_SPAWN_FAILED: uint8 = 105;
export const KIND_EXITED: uint8 = 106;
export const KIND_BYE: uint8 = 107;
export const KIND_FOREGROUND_IS: uint8 = 108;

export struct HelloPayload {
	version: uint32;
}

// NativePty.open(commandLine, cols, rows, cwd, cellWidth, cellHeight, shellScripts, given)
// env entries are "KEY=VALUE" strings passed as the 'given' argument to NativePty.open.
export struct SpawnPayload {
	commandLine: string;
	cols: int32;
	rows: int32;
	cwd: string | null;
	cellWidth: int32;
	cellHeight: int32;
	shellScripts: string | null;
	env: string[];
}

export struct ResizePayload { cols: int32; rows: int32; cellWidth: int32; cellHeight: int32; }
export struct SignalPayload { signal: int32; }

export enum GoodbyeMode { Handover, Shutdown }
export struct GoodbyePayload { mode: GoodbyeMode; }

export struct HeldExit {
	code: int32 | null;
	signal: int32 | null;
}

export struct HeldPane {
	id: uint32;
	pid: uint32;
	cols: int32;
	rows: int32;
	exit: HeldExit | null;
}

export enum PreviousMode { None, Handover, Crash }

export struct WelcomePayload {
	version: uint32;
	instance: string;
	pid: uint32;
	build: string;
	draining: boolean;
	previous: PreviousMode;
	panes: HeldPane[];
}

export struct SpawnedPayload { pid: uint32; }
export struct SpawnFailedPayload { error: string; }
export struct ExitedPayload { exit: HeldExit; }

export struct ForegroundIsPayload {
	pgid: int32;
	busy: boolean;
	foreground: string;
	unseen: boolean;
}

export struct HolderFrame {
	kind: uint8;
	pane: uint32;
	payload: uint8[];
}

export enum HolderDecodeError {
	OversizedFrame,
	UnknownKind,
	TruncatedHeader,
	TruncatedPayload,
}

export interface HolderDecoder {
	pending: uint8[];
	failed: HolderDecodeError | null;
}

export function create(this typeof HolderDecoder): HolderDecoder {
	return { pending: [], failed: null };
}

export function holderFrame(kind: uint8, pane: uint32, payload: Readonly<Span<uint8>>): uint8[] {
	const length = payload.length as uint32;
	const out: uint8[] = [
		kind,
		(pane & 0xff) as uint8,
		((pane >> 8) & 0xff) as uint8,
		((pane >> 16) & 0xff) as uint8,
		((pane >> 24) & 0xff) as uint8,
		(length & 0xff) as uint8,
		((length >> 8) & 0xff) as uint8,
		((length >> 16) & 0xff) as uint8,
		((length >> 24) & 0xff) as uint8,
	];
	out.append(payload);
	return out;
}

export function encodeHello(p: HelloPayload): uint8[] {
	return holderFrame(KIND_HELLO, 0 as uint32, JSON.stringify(p).asBytes());
}

export function encodeSpawn(pane: uint32, p: SpawnPayload): uint8[] {
	return holderFrame(KIND_SPAWN, pane, JSON.stringify(p).asBytes());
}

export function encodeInput(pane: uint32, bytes: Readonly<Span<uint8>>): uint8[] {
	return holderFrame(KIND_INPUT, pane, bytes);
}

export function encodeResize(pane: uint32, p: ResizePayload): uint8[] {
	return holderFrame(KIND_RESIZE, pane, JSON.stringify(p).asBytes());
}

export function encodeSignal(pane: uint32, p: SignalPayload): uint8[] {
	return holderFrame(KIND_SIGNAL, pane, JSON.stringify(p).asBytes());
}

export function encodeRelease(pane: uint32): uint8[] {
	return holderFrame(KIND_RELEASE, pane, []);
}

export function encodeGoodbye(p: GoodbyePayload): uint8[] {
	return holderFrame(KIND_GOODBYE, 0 as uint32, JSON.stringify(p).asBytes());
}

export function encodeForeground(pane: uint32): uint8[] {
	return holderFrame(KIND_FOREGROUND, pane, []);
}

export function encodeDrain(): uint8[] {
	return holderFrame(KIND_DRAIN, 0 as uint32, []);
}

export function encodeWelcome(p: WelcomePayload): uint8[] {
	return holderFrame(KIND_WELCOME, 0 as uint32, JSON.stringify(p).asBytes());
}

export function encodeTail(pane: uint32, bytes: uint8[]): uint8[] {
	return holderFrame(KIND_TAIL, pane, bytes);
}

export function encodeOutput(pane: uint32, bytes: uint8[]): uint8[] {
	return holderFrame(KIND_OUTPUT, pane, bytes);
}

export function encodeSpawned(pane: uint32, p: SpawnedPayload): uint8[] {
	return holderFrame(KIND_SPAWNED, pane, JSON.stringify(p).asBytes());
}

export function encodeSpawnFailed(pane: uint32, p: SpawnFailedPayload): uint8[] {
	return holderFrame(KIND_SPAWN_FAILED, pane, JSON.stringify(p).asBytes());
}

export function encodeExited(pane: uint32, p: ExitedPayload): uint8[] {
	return holderFrame(KIND_EXITED, pane, JSON.stringify(p).asBytes());
}

export function encodeBye(): uint8[] {
	return holderFrame(KIND_BYE, 0 as uint32, []);
}

export function encodeForegroundIs(pane: uint32, p: ForegroundIsPayload): uint8[] {
	return holderFrame(KIND_FOREGROUND_IS, pane, JSON.stringify(p).asBytes());
}

function controlText(payload: uint8[]): Result<string, string> {
	const text = payload.asString();
	const back = text.asBytes();
	if (back.length != payload.length) { return Result.err("payload is not valid UTF-8"); }
	for (let i: int32 = 0; i < payload.length; i++) {
		if (back[i] != payload[i]) { return Result.err("payload is not valid UTF-8"); }
	}
	return Result.ok(text);
}

export function parseHelloPayload(payload: uint8[]): Result<HelloPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<HelloPayload>(text);
}

export function parseSpawnPayload(payload: uint8[]): Result<SpawnPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<SpawnPayload>(text);
}

export function parseResizePayload(payload: uint8[]): Result<ResizePayload, string> {
	const text = try controlText(payload);
	return JSON.parse<ResizePayload>(text);
}

export function parseSignalPayload(payload: uint8[]): Result<SignalPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<SignalPayload>(text);
}

export function parseGoodbyePayload(payload: uint8[]): Result<GoodbyePayload, string> {
	const text = try controlText(payload);
	return JSON.parse<GoodbyePayload>(text);
}

export function parseWelcomePayload(payload: uint8[]): Result<WelcomePayload, string> {
	const text = try controlText(payload);
	return JSON.parse<WelcomePayload>(text);
}

export function parseSpawnedPayload(payload: uint8[]): Result<SpawnedPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<SpawnedPayload>(text);
}

export function parseSpawnFailedPayload(payload: uint8[]): Result<SpawnFailedPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<SpawnFailedPayload>(text);
}

export function parseExitedPayload(payload: uint8[]): Result<ExitedPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<ExitedPayload>(text);
}

export function parseForegroundIsPayload(payload: uint8[]): Result<ForegroundIsPayload, string> {
	const text = try controlText(payload);
	return JSON.parse<ForegroundIsPayload>(text);
}

export function checkHelloVersion(h: HelloPayload): Result<void, string> {
	if (h.version != HOLDER_VERSION) {
		return Result.err(`unsupported version ${h.version}: expected ${HOLDER_VERSION}`);
	}
	return Result.ok(null);
}

export function checkWelcomeVersion(w: WelcomePayload): Result<void, string> {
	if (w.version != HOLDER_VERSION) {
		return Result.err(`unsupported version ${w.version}: expected ${HOLDER_VERSION}`);
	}
	return Result.ok(null);
}

function knownKind(kind: uint8): boolean {
	const k = kind as int32;
	return (k >= 1 && k <= 9) || (k >= 101 && k <= 108);
}

function u32LE(bytes: uint8[], at: int32): uint32 {
	return (bytes[at] as uint32) |
		((bytes[at + 1] as uint32) << 8) |
		((bytes[at + 2] as uint32) << 16) |
		((bytes[at + 3] as uint32) << 24);
}

function decodeFrame(
	bytes: uint8[],
	at: int32,
	out: HolderFrame[],
): Result<int32, HolderDecodeError> {
	if (bytes.length - at < HOLDER_HEADER_BYTES) { return Result.ok(at); }
	const kind = bytes[at];
	if (!knownKind(kind)) { return Result.err(HolderDecodeError.UnknownKind); }
	const pane = u32LE(bytes, at + 1);
	const length = u32LE(bytes, at + 5);
	if ((length as int64) > (HOLDER_MAX_PAYLOAD as int64)) {
		return Result.err(HolderDecodeError.OversizedFrame);
	}
	const start = at + HOLDER_HEADER_BYTES;
	const end = start + (length as int32);
	if (bytes.length < end) { return Result.ok(at); }
	out.push({ kind: kind, pane: pane, payload: bytes[start..end].slice() });
	return Result.ok(end);
}

function drainDecoder(
	bytes: uint8[],
	out: HolderFrame[],
): Result<int32, HolderDecodeError> {
	let at: int32 = 0;
	while (true) {
		const next = try decodeFrame(bytes, at, out);
		if (next == at) { return Result.ok(at); }
		at = next;
	}
}

export function push(
	this d: HolderDecoder,
	chunk: uint8[],
): Result<HolderFrame[], HolderDecodeError> {
	const failed = d.failed;
	if (failed !== null) { return Result.err(failed); }
	const held = d.pending.length > 0;
	if (held) { d.pending.append(chunk); }
	const bytes = held ? d.pending : chunk;
	const out: HolderFrame[] = [];
	const drained = drainDecoder(bytes, out);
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

export function endOfStream(d: HolderDecoder): HolderDecodeError | null {
	const failed = d.failed;
	if (failed !== null) { return failed; }
	if (d.pending.length == 0) { return null; }
	if (d.pending.length < HOLDER_HEADER_BYTES) { return HolderDecodeError.TruncatedHeader; }
	return HolderDecodeError.TruncatedPayload;
}
