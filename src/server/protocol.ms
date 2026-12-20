import {
	Axis,
	CellRect,
	Node,
	NodeKind,
	Pane,
	PaneId,
	SessionId,
	TabId,
	panes,
} from "../workspace/tree";
import {
	CommandKind,
	Direction,
	EventKind,
	Session,
	Tab,
	TabEntry,
	WorkspaceCommand,
	WorkspaceEvent,
} from "../workspace/workspace";
import { append } from "../pty/bytes";
import { FOREGROUND_WORDS, PaneContext } from "../workspace/paneContext";
import {
	MAX_PROGRAM_REPORTS, ProgramNeed, ProgramReport, ProgramState,
} from "../vt/programStatus";
import { deflateRaw } from "std/compress/deflate";
import { HARO_BUILD, HARO_RELEASE } from "./buildVersion";
import { CompressFormat, InflateStream, createInflate, inflateFeed, inflateFinish } from "std/compress/inflate";

export const PROTOCOL_VERSION: uint32 = 15;
export const OLDEST_PROTOCOL: uint32 = 4;
const SPLIT_SIDE_PROTOCOL: uint32 = 5;
const SEEN_TURNS_PROTOCOL: uint32 = 6;
const FOCUS_FROM_PROTOCOL: uint32 = 7;
export const HEADER_BYTES: int32 = 5;
export const MAX_PAYLOAD_BYTES: int32 = 64 * 1024 * 1024;
export const MAX_TREE_DEPTH: int32 = 128;
export const PACK_AT_BYTES: int32 = 4 * 1024;
export const PACKED: uint8 = 0x80;
const PACKED_LENGTH_BYTES: int32 = 4;
const PACK_LEVEL: int32 = 1;
const INFLATE_STEP_BYTES: int32 = 16 * 1024;

export enum Role {
	Window,
	Cli,
}

export enum ScreenFormat {
	VtBytes,
	Native,
}

export enum MessageKind {
	Hello,
	Welcome,
	Attach,
	Layout,
	Screen,
	Command,
	Event,
	Input,
	Output,
	Fit,
	Exited,
	Failed,
	AskBusy,
	Busy,
	Refused,
	Bye,
	Stop,
	AskStatus,
	Status,
	Ping,
	Pong,
	Proxied,
	Unseen,
	Looked,
	Agent,
	Sync,
	Restart,
	Pause,
	Paused,
}

const SCREEN_FIELDS_BYTES: int32 = 17;
export const MAX_SCREEN_BYTES: int32 = MAX_PAYLOAD_BYTES - SCREEN_FIELDS_BYTES;

export struct Message = match (kind: MessageKind) {
	MessageKind.Hello => {
		version: uint32,
		role: Role,
		cols: int32,
		rows: int32,
		vtBuild: string,
	},
	MessageKind.Welcome => {
		version: uint32,
		serverPid: int32,
		vtBuild: string,
		build: string,
		release: string,
	},
	MessageKind.Attach => {},
	MessageKind.Layout => {
		sessions: Session[], tabs: Tab[], active: TabId | null,
		contexts: PaneContext[],
	},
	MessageKind.Screen => {
		pane: PaneId,
		cols: int32,
		rows: int32,
		format: ScreenFormat,
		bytes: uint8[],
	},
	MessageKind.Command => { command: WorkspaceCommand },
	MessageKind.Event => { event: WorkspaceEvent },
	MessageKind.Input => { pane: PaneId, bytes: uint8[] },
	MessageKind.Output => { pane: PaneId, seq: uint64, bytes: uint8[] },
	MessageKind.Fit => { cols: int32, rows: int32 },
	MessageKind.Exited => { pane: PaneId, code: int32 },
	MessageKind.Failed => { pane: PaneId, reason: string },
	MessageKind.AskBusy => { pane: PaneId },
	MessageKind.Busy => { pane: PaneId, busy: boolean },
	MessageKind.Refused => { reason: string },
	MessageKind.Bye => {},
	MessageKind.Stop => {},
	MessageKind.AskStatus => {},
	MessageKind.Status => { listeners: string[], clients: string[] },
	MessageKind.Ping => { nonce: uint64, rttMicros: uint32 },
	MessageKind.Pong => { nonce: uint64 },
	MessageKind.Proxied => {},
	MessageKind.Unseen => { pane: PaneId, unseen: boolean },
	MessageKind.Looked => { pane: PaneId, turns: uint64 },
	MessageKind.Agent => { pane: PaneId, agent: string, session: string, args: string },
	MessageKind.Sync => { pane: PaneId },
	MessageKind.Restart => {},
	MessageKind.Pause => {},
	MessageKind.Paused => {},
};

export enum ProtocolError {
	PayloadTooLarge,
	UnknownMessageType,
	PayloadTruncated,
	TrailingBytes,
	UnknownRole,
	UnknownScreenFormat,
	UnknownCommand,
	UnknownEvent,
	UnknownAxis,
	UnknownDirection,
	UnknownNodeKind,
	BadPresenceTag,
	MalformedText,
	RatioOutOfRange,
	TreeTooDeep,
	BadPacking,
	InvalidSession,
	InvalidContext,
	NewerThanPeer,
}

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
];
export const ROLES: Role[] = [Role.Window, Role.Cli];
export const SCREEN_FORMATS: ScreenFormat[] = [
	ScreenFormat.VtBytes,
	ScreenFormat.Native,
];
export const AXES: Axis[] = [Axis.SideBySide, Axis.Stacked];
export const NODE_KINDS: NodeKind[] = [NodeKind.Pane, NodeKind.Split];
export const DIRECTIONS: Direction[] = [
	Direction.Left,
	Direction.Right,
	Direction.Up,
	Direction.Down,
];
export const COMMAND_KINDS: CommandKind[] = [
	CommandKind.NewTab,
	CommandKind.CloseTab,
	CommandKind.GotoTab,
	CommandKind.CycleTab,
	CommandKind.MoveTab,
	CommandKind.RenameTab,
	CommandKind.Split,
	CommandKind.ClosePane,
	CommandKind.FocusPane,
	CommandKind.FocusDirection,
	CommandKind.CyclePane,
	CommandKind.Resize,
	CommandKind.MoveDivider,
	CommandKind.ToggleZoom,
	CommandKind.Fit,
	CommandKind.NewSession,
	CommandKind.SelectSession,
	CommandKind.RenameSession,
	CommandKind.SelectTab,
	CommandKind.SwapPanes,
];
export const EVENT_KINDS: EventKind[] = [
	EventKind.PaneClosed,
	EventKind.TabsChanged,
	EventKind.PaneOpened,
	EventKind.PaneResized,
	EventKind.ZoomChanged,
	EventKind.FocusChanged,
	EventKind.WorkspaceEmpty,
];

export function spoken(version: uint32): boolean {
	return version >= OLDEST_PROTOCOL && version <= PROTOCOL_VERSION;
}

export function splitsBefore(version: uint32): boolean {
	return version >= SPLIT_SIDE_PROTOCOL;
}

export function countsSeenTurns(version: uint32): boolean {
	return version >= SEEN_TURNS_PROTOCOL;
}

export function swapsPanes(version: uint32): boolean { return version >= 8; }

export function recordsAgents(version: uint32): boolean { return version >= 9; }

export function tracksUpstream(version: uint32): boolean { return version >= 10; }

// A server names its build in Welcome, so a window of another build replaces it.
export function tellsBuild(version: uint32): boolean { return version >= 11; }

// Protocol 12 to 14 sent a build time no build ever set; 15 sends the declared release in its place, so a
// window replaces only a server of an older release.
function sentBuiltAt(version: uint32): boolean { return version >= 12 && version < 15; }

export function tellsRelease(version: uint32): boolean { return version >= 15; }

// A planned restart: the server hands its programs over to the next one instead of ending them.
export function handsOver(version: uint32): boolean { return version >= 13; }

// Before a planned restart the server pauses a window's typing: the window answers behind every keystroke
// it already sent and holds what it types next until it is attached to the next server.
export function pausesInput(version: uint32): boolean { return version >= 14; }

export function focusesFrom(version: uint32): boolean {
	return version >= FOCUS_FROM_PROTOCOL;
}

const VERSION_REFUSAL_HEAD = "protocol version ";
const VERSION_REFUSAL_MARK = " refused: ";

export function versionRefusal(asked: uint32, because: string): string {
	return `${VERSION_REFUSAL_HEAD}${asked}${VERSION_REFUSAL_MARK}${because}`;
}

export function refusesVersion(reason: string): boolean {
	return reason.startsWith(VERSION_REFUSAL_HEAD) && reason.includes(VERSION_REFUSAL_MARK);
}

export function greet(
	version: uint32,
	serverPid: int32,
	vtBuild: string,
	build: string = HARO_BUILD,
	release: string = HARO_RELEASE,
): Message {
	if (!spoken(version)) {
		return {
			kind: MessageKind.Refused,
			reason: versionRefusal(
				version,
				`this server speaks ${OLDEST_PROTOCOL} to ${PROTOCOL_VERSION}`,
			),
		};
	}
	return {
		kind: MessageKind.Welcome,
		version: version,
		serverPid: serverPid,
		vtBuild: vtBuild,
		build: build,
		release: release,
	};
}

export function screenFormat(
	clientVtBuild: string,
	serverVtBuild: string,
): ScreenFormat {
	if (clientVtBuild.length > 0 && clientVtBuild == serverVtBuild) {
		return ScreenFormat.Native;
	}
	return ScreenFormat.VtBytes;
}

interface Writer {
	bytes: uint8[];
	tooDeep: boolean;
	version: uint32;
	newerThanPeer: boolean;
}

function u8(this w: Writer, v: uint8): void {
	w.bytes.push(v);
}

function u32(this w: Writer, v: uint32): void {
	w.bytes.push(((v >> 24) & 0xff) as uint8);
	w.bytes.push(((v >> 16) & 0xff) as uint8);
	w.bytes.push(((v >> 8) & 0xff) as uint8);
	w.bytes.push((v & 0xff) as uint8);
}

function u64(this w: Writer, v: uint64): void {
	w.u32(((v >> 32) & 0xffffffff) as uint32);
	w.u32((v & 0xffffffff) as uint32);
}

function i32(this w: Writer, v: int32): void {
	w.u32(v as uint32);
}

function i64(this w: Writer, v: int64): void {
	w.u64(v as uint64);
}

function f64(this w: Writer, v: float64): void {
	const bits = Buffer.alloc(8);
	bits.writeDoubleBE(v, 0);
	for (const b of bits) { w.bytes.push(b); }
}

function flag(this w: Writer, present: boolean): void {
	w.u8(present ? 1 : 0);
}

function blob(this w: Writer, bytes: Readonly<Span<uint8>>): void {
	w.u32(bytes.length as uint32);
	w.bytes.append(bytes);
}

function text(this w: Writer, s: string): void {
	w.blob(s.asBytes());
}

function texts(this w: Writer, list: string[]): void {
	w.u32(list.length as uint32);
	for (const s of list) { w.text(s); }
}

function optionalText(this w: Writer, s: string | null): void {
	w.flag(s !== null);
	if (s !== null) { w.text(s); }
}

function pane(this w: Writer, id: PaneId): void {
	w.i32(id as int32);
}

function optionalPane(this w: Writer, id: PaneId | null): void {
	w.flag(id !== null);
	if (id !== null) { w.pane(id); }
}

function tab(this w: Writer, id: TabId): void {
	w.i32(id as int32);
}

function optionalTab(this w: Writer, id: TabId | null): void {
	w.flag(id !== null);
	if (id !== null) { w.tab(id); }
}

function rect(this w: Writer, r: CellRect): void {
	w.i32(r.x);
	w.i32(r.y);
	w.i32(r.cols);
	w.i32(r.rows);
}

function node(this w: Writer, n: Node, depth: int32): void {
	if (depth > MAX_TREE_DEPTH) {
		w.tooDeep = true;
		return;
	}
	w.u8(n.kind as uint8);
	if (n.kind == NodeKind.Pane) {
		w.pane(n.pane.id);
		w.optionalPane(n.pane.origin);
		w.i64(n.pane.focusedAt);
		w.rect(n.pane.rect);
		return;
	}
	w.u8(n.split.axis as uint8);
	w.f64(n.split.ratio);
	w.node(n.split.first, depth + 1);
	w.node(n.split.second, depth + 1);
}

function command(this w: Writer, c: WorkspaceCommand): void {
	w.u8(c.kind as uint8);
	if (c.kind == CommandKind.NewSession) {
		w.optionalText(c.name);
	} else if (c.kind == CommandKind.SelectSession || c.kind == CommandKind.RenameSession) {
		w.i32(c.session as int32);
		if (c.kind == CommandKind.RenameSession) { w.text(c.name); }
	} else if (c.kind == CommandKind.CloseTab || c.kind == CommandKind.SelectTab) {
		w.tab(c.tab);
	} else if (c.kind == CommandKind.GotoTab) {
		w.i32(c.index);
	} else if (
		c.kind == CommandKind.CycleTab ||
		c.kind == CommandKind.MoveTab ||
		c.kind == CommandKind.CyclePane
	) {
		w.i32(c.by);
	} else if (c.kind == CommandKind.RenameTab) {
		w.tab(c.tab);
		w.optionalText(c.title);
	} else if (c.kind == CommandKind.Split) {
		w.pane(c.pane);
		w.u8(c.axis as uint8);
		if (splitsBefore(w.version)) {
			w.flag(c.before);
		} else if (c.before) {
			w.newerThanPeer = true;
		}
	} else if (
		c.kind == CommandKind.ClosePane || c.kind == CommandKind.FocusPane
	) {
		w.pane(c.pane);
	} else if (c.kind == CommandKind.FocusDirection) {
		w.u8(c.direction as uint8);
		if (focusesFrom(w.version)) {
			w.optionalPane(c.from);
		} else if (c.from !== null) {
			w.newerThanPeer = true;
		}
	} else if (c.kind == CommandKind.SwapPanes) {
		if (!swapsPanes(w.version)) { w.newerThanPeer = true; }
		w.pane(c.pane);
		w.pane(c.active);
	} else if (c.kind == CommandKind.Resize) {
		w.u8(c.direction as uint8);
		w.i32(c.cells);
	} else if (c.kind == CommandKind.MoveDivider) {
		w.pane(c.pane);
		w.u8(c.axis as uint8);
		w.i32(c.by);
	}
}

function event(this w: Writer, e: WorkspaceEvent): void {
	w.u8(e.kind as uint8);
	if (e.kind == EventKind.PaneClosed || e.kind == EventKind.FocusChanged) {
		w.pane(e.pane);
	} else if (e.kind == EventKind.TabsChanged) {
		w.u32(e.tabs.length as uint32);
		for (const entry of e.tabs) {
			w.tab(entry.id);
			w.optionalText(entry.title);
		}
		w.optionalTab(e.active);
	} else if (e.kind == EventKind.PaneOpened) {
		w.pane(e.pane);
		w.tab(e.tab);
		w.optionalPane(e.origin);
		w.rect(e.rect);
	} else if (e.kind == EventKind.PaneResized) {
		w.pane(e.pane);
		w.rect(e.rect);
	} else if (e.kind == EventKind.ZoomChanged) {
		w.tab(e.tab);
		w.optionalPane(e.pane);
	}
}

function output(this w: Writer, id: PaneId, seq: uint64, bytes: Readonly<Span<uint8>>): void {
	w.pane(id);
	w.u64(seq);
	w.blob(bytes);
}

function payload(this w: Writer, m: Message): void {
	if (m.kind == MessageKind.Hello) {
		w.u32(m.version);
		w.u8(m.role as uint8);
		w.i32(m.cols);
		w.i32(m.rows);
		w.text(m.vtBuild);
	} else if (m.kind == MessageKind.Welcome) {
		w.u32(m.version);
		w.i32(m.serverPid);
		w.text(m.vtBuild);
		if (tellsBuild(m.version)) { w.text(m.build); }
		if (sentBuiltAt(m.version)) { w.i64(0); }
		if (tellsRelease(m.version)) { w.text(m.release); }
	} else if (m.kind == MessageKind.Layout) {
		w.u32(m.sessions.length as uint32);
		for (const s of m.sessions) {
			w.i32(s.id as int32);
			w.text(s.name);
			w.optionalTab(s.active);
			w.i32(s.cols);
			w.i32(s.rows);
		}
		w.u32(m.tabs.length as uint32);
		for (const t of m.tabs) {
			w.tab(t.id);
			w.i32(t.session as int32);
			w.optionalText(t.title);
			w.node(t.root, 1);
			w.pane(t.focused);
			w.optionalPane(t.zoomed);
		}
		w.optionalTab(m.active);
		w.u32(m.contexts.length as uint32);
		for (const c of m.contexts) {
			w.pane(c.pane);
			w.text(c.cwd);
			w.text(c.root);
			w.text(c.folder);
			w.text(c.repo);
			w.text(c.branch);
			w.text(c.error);
			w.u32(c.programs.length as uint32);
			for (const p of c.programs) {
				w.text(p.id);
				w.i32(p.state as int32);
				w.i32(p.need as int32);
				w.i32(p.progress);
				w.text(p.app);
				w.text(p.title);
				w.text(p.message);
			}
			if (countsSeenTurns(w.version)) {
				w.u64(c.turns);
				w.u64(c.seen);
				w.texts(c.foreground);
			}
			if (recordsAgents(w.version)) { w.text(c.resumes); }
			if (tracksUpstream(w.version)) {
				w.text(c.upstream);
				w.i32(c.ahead);
				w.i32(c.behind);
				w.flag(c.syncing);
			}
		}
	} else if (m.kind == MessageKind.Screen) {
		w.pane(m.pane);
		w.i32(m.cols);
		w.i32(m.rows);
		w.u8(m.format as uint8);
		w.blob(m.bytes);
	} else if (m.kind == MessageKind.Command) {
		w.command(m.command);
	} else if (m.kind == MessageKind.Event) {
		w.event(m.event);
	} else if (m.kind == MessageKind.Input) {
		w.pane(m.pane);
		w.blob(m.bytes);
	} else if (m.kind == MessageKind.Output) {
		w.output(m.pane, m.seq, m.bytes);
	} else if (m.kind == MessageKind.Fit) {
		w.i32(m.cols);
		w.i32(m.rows);
	} else if (m.kind == MessageKind.Exited) {
		w.pane(m.pane);
		w.i32(m.code);
	} else if (m.kind == MessageKind.Failed) {
		w.pane(m.pane);
		w.text(m.reason);
	} else if (m.kind == MessageKind.AskBusy) {
		w.pane(m.pane);
	} else if (m.kind == MessageKind.Busy) {
		w.pane(m.pane);
		w.flag(m.busy);
	} else if (m.kind == MessageKind.Refused) {
		w.text(m.reason);
	} else if (m.kind == MessageKind.Status) {
		w.texts(m.listeners);
		w.texts(m.clients);
	} else if (m.kind == MessageKind.Ping) {
		w.u64(m.nonce);
		w.u32(m.rttMicros);
	} else if (m.kind == MessageKind.Pong) {
		w.u64(m.nonce);
	} else if (m.kind == MessageKind.Unseen) {
		w.pane(m.pane);
		w.flag(m.unseen);
	} else if (m.kind == MessageKind.Looked) {
		if (!countsSeenTurns(w.version)) { w.newerThanPeer = true; }
		w.pane(m.pane);
		w.u64(m.turns);
	} else if (m.kind == MessageKind.Agent) {
		if (!recordsAgents(w.version)) { w.newerThanPeer = true; }
		w.pane(m.pane);
		w.text(m.agent);
		w.text(m.session);
		w.text(m.args);
	} else if (m.kind == MessageKind.Sync) {
		if (!tracksUpstream(w.version)) { w.newerThanPeer = true; }
		w.pane(m.pane);
	} else if (m.kind == MessageKind.Restart) {
		if (!handsOver(w.version)) { w.newerThanPeer = true; }
	} else if (m.kind == MessageKind.Pause || m.kind == MessageKind.Paused) {
		if (!pausesInput(w.version)) { w.newerThanPeer = true; }
	}
}

function started(kind: MessageKind, version: uint32): Writer {
	const w: Writer = { bytes: [], tooDeep: false, version: version, newerThanPeer: false };
	w.u32(0);
	w.u8(kind as uint8);
	return w;
}

export function encode(
	m: Message,
	version: uint32 = PROTOCOL_VERSION,
): Result<uint8[], ProtocolError> {
	const w = started(m.kind, version);
	w.payload(m);
	return w.sealed();
}

export function encodeOutput(
	id: PaneId,
	seq: uint64,
	bytes: Readonly<Span<uint8>>,
): Result<uint8[], ProtocolError> {
	const w = started(MessageKind.Output, PROTOCOL_VERSION);
	w.output(id, seq, bytes);
	return w.sealed();
}

function sealed(this w: Writer): Result<uint8[], ProtocolError> {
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

export function packed(frame: uint8[]): uint8[] {
	const length = frame.length - HEADER_BYTES;
	if (length < PACK_AT_BYTES) { return frame; }
	const squeezed = deflateRaw(frame[HEADER_BYTES..frame.length].slice(), PACK_LEVEL);
	if (!squeezed.ok || squeezed.value.length + PACKED_LENGTH_BYTES >= length) { return frame; }
	const w: Writer = { bytes: [], tooDeep: false };
	w.u32((squeezed.value.length + PACKED_LENGTH_BYTES) as uint32);
	w.u8(frame[4] | PACKED);
	w.u32(length as uint32);
	w.bytes.append(squeezed.value);
	return w.bytes;
}

function abandoned(stream: InflateStream): ProtocolError {
	const _freed = inflateFinish(stream);
	return ProtocolError.BadPacking;
}

function unpacked(bytes: uint8[], start: int32, end: int32): Result<uint8[], ProtocolError> {
	if (end - start < PACKED_LENGTH_BYTES) { return Result.err(ProtocolError.PayloadTruncated); }
	const length = bigEndian(bytes, start);
	if ((length as int64) > (MAX_PAYLOAD_BYTES as int64)) { return Result.err(ProtocolError.PayloadTooLarge); }
	const stream = createInflate(CompressFormat.Deflate);
	const out: uint8[] = [];
	let at = start + PACKED_LENGTH_BYTES;
	while (at < end) {
		const step = Math.min(end, at + INFLATE_STEP_BYTES);
		const got = inflateFeed(stream, bytes[at..step].slice());
		if (!got.ok) { return Result.err(ProtocolError.BadPacking); }
		out.append(got.value);
		if ((out.length as int64) > (length as int64)) { return Result.err(abandoned(stream)); }
		at = step;
	}
	const tail = inflateFinish(stream);
	if (!tail.ok) { return Result.err(ProtocolError.BadPacking); }
	out.append(tail.value);
	if ((out.length as int64) != (length as int64)) { return Result.err(ProtocolError.BadPacking); }
	return Result.ok(out);
}

interface Reader {
	bytes: uint8[];
	at: int32;
	end: int32;
	version: uint32;
}

function code<T>(
	table: T[],
	value: uint8,
	unknown: ProtocolError,
): Result<T, ProtocolError> {
	if ((value as int32) >= table.length) { return Result.err(unknown); }
	return Result.ok(table[value as int32]);
}

function take(this r: Reader, count: int32): Result<int32, ProtocolError> {
	if (count < 0 || r.end - r.at < count) {
		return Result.err(ProtocolError.PayloadTruncated);
	}
	const at = r.at;
	r.at += count;
	return Result.ok(at);
}

function u8(this r: Reader): Result<uint8, ProtocolError> {
	const at = try r.take(1);
	return Result.ok(r.bytes[at]);
}

function bigEndian(bytes: uint8[], at: int32): uint32 {
	return (bytes[at] as uint32) << 24 |
		(bytes[at + 1] as uint32) << 16 |
		(bytes[at + 2] as uint32) << 8 |
		bytes[at + 3] as uint32;
}

function u32(this r: Reader): Result<uint32, ProtocolError> {
	const at = try r.take(4);
	return Result.ok(bigEndian(r.bytes, at));
}

function u64(this r: Reader): Result<uint64, ProtocolError> {
	const high = try r.u32();
	const low = try r.u32();
	return Result.ok((high as uint64) << 32 | low as uint64);
}

function i32(this r: Reader): Result<int32, ProtocolError> {
	const v = try r.u32();
	if (v < 0x80000000) { return Result.ok(v as int32); }
	return Result.ok(-((~v) as int32) - 1);
}

function i64(this r: Reader): Result<int64, ProtocolError> {
	const v = try r.u64();
	if (v < 0x8000000000000000) { return Result.ok(v as int64); }
	return Result.ok(-((~v) as int64) - 1);
}

function f64(this r: Reader): Result<float64, ProtocolError> {
	const at = try r.take(8);
	const bits = Buffer.from(r.bytes[at..at + 8]);
	return Result.ok(bits.readDoubleBE(0));
}

function flag(this r: Reader): Result<boolean, ProtocolError> {
	const v = try r.u8();
	if (v > 1) { return Result.err(ProtocolError.BadPresenceTag); }
	return Result.ok(v == 1);
}

function count(this r: Reader): Result<int32, ProtocolError> {
	const n = try r.u32();
	if ((n as int64) > ((r.end - r.at) as int64)) {
		return Result.err(ProtocolError.PayloadTruncated);
	}
	return Result.ok(n as int32);
}

function blob(this r: Reader): Result<uint8[], ProtocolError> {
	const n = try r.count();
	const at = try r.take(n);
	return Result.ok(r.bytes[at..at + n].slice());
}

function text(this r: Reader): Result<string, ProtocolError> {
	const bytes = Buffer.from(try r.blob());
	if (!Buffer.isUtf8(bytes)) {
		return Result.err(ProtocolError.MalformedText);
	}
	return Result.ok(bytes.toString());
}

function texts(this r: Reader): Result<string[], ProtocolError> {
	const n = try r.count();
	const out: string[] = [];
	for (let i: int32 = 0; i < n; i++) { out.push(try r.text()); }
	return Result.ok(out);
}

function optionalText(this r: Reader): Result<string | null, ProtocolError> {
	if (!(try r.flag())) { return Result.ok(null); }
	return Result.ok(try r.text());
}

function pane(this r: Reader): Result<PaneId, ProtocolError> {
	return Result.ok((try r.i32()) as PaneId);
}

function optionalPane(this r: Reader): Result<PaneId | null, ProtocolError> {
	if (!(try r.flag())) { return Result.ok(null); }
	return Result.ok(try r.pane());
}

function tab(this r: Reader): Result<TabId, ProtocolError> {
	return Result.ok((try r.i32()) as TabId);
}

function optionalTab(this r: Reader): Result<TabId | null, ProtocolError> {
	if (!(try r.flag())) { return Result.ok(null); }
	return Result.ok(try r.tab());
}

function session(this r: Reader): Result<SessionId, ProtocolError> {
	const id = try r.i32();
	if (id < 1) { return Result.err(ProtocolError.InvalidSession); }
	return Result.ok(id as SessionId);
}

function rect(this r: Reader): Result<CellRect, ProtocolError> {
	const x = try r.i32();
	const y = try r.i32();
	const cols = try r.i32();
	const rows = try r.i32();
	return Result.ok({ x: x, y: y, cols: cols, rows: rows });
}

function axis(this r: Reader): Result<Axis, ProtocolError> {
	return code(AXES, try r.u8(), ProtocolError.UnknownAxis);
}

function direction(this r: Reader): Result<Direction, ProtocolError> {
	return code(DIRECTIONS, try r.u8(), ProtocolError.UnknownDirection);
}

function node(this r: Reader, depth: int32): Result<Node, ProtocolError> {
	if (depth > MAX_TREE_DEPTH) {
		return Result.err(ProtocolError.TreeTooDeep);
	}
	const kind = try code(NODE_KINDS, try r.u8(), ProtocolError.UnknownNodeKind);
	if (kind == NodeKind.Pane) {
		const id = try r.pane();
		const origin = try r.optionalPane();
		const focusedAt = try r.i64();
		const placed = try r.rect();
		const leaf: Pane = {
			id: id,
			origin: origin,
			focusedAt: focusedAt,
			rect: placed,
		};
		return Result.ok({ kind: NodeKind.Pane, pane: leaf });
	}
	const along = try r.axis();
	const ratio = try r.f64();
	if (!(ratio >= 0 && ratio <= 1)) {
		return Result.err(ProtocolError.RatioOutOfRange);
	}
	const first = try r.node(depth + 1);
	const second = try r.node(depth + 1);
	return Result.ok({
		kind: NodeKind.Split,
		split: { axis: along, ratio: ratio, first: first, second: second },
	});
}

function command(this r: Reader): Result<WorkspaceCommand, ProtocolError> {
	const kind = try code(
		COMMAND_KINDS,
		try r.u8(),
		ProtocolError.UnknownCommand,
	);
	return match (kind) {
		CommandKind.NewSession => {
			const name = try r.optionalText();
			Result.ok({ kind: CommandKind.NewSession, name: name })
		},
		CommandKind.SelectSession => {
			const id = try r.session();
			Result.ok({ kind: CommandKind.SelectSession, session: id })
		},
		CommandKind.RenameSession => {
			const id = try r.session();
			const name = try r.text();
			Result.ok({ kind: CommandKind.RenameSession, session: id, name: name })
		},
		CommandKind.SelectTab => {
			const id = try r.tab();
			Result.ok({ kind: CommandKind.SelectTab, tab: id })
		},
		CommandKind.NewTab => Result.ok({ kind: CommandKind.NewTab }),
		CommandKind.CloseTab => {
			const id = try r.tab();
			Result.ok({ kind: CommandKind.CloseTab, tab: id })
		},
		CommandKind.GotoTab => {
			const index = try r.i32();
			Result.ok({ kind: CommandKind.GotoTab, index: index })
		},
		CommandKind.CycleTab => {
			const by = try r.i32();
			Result.ok({ kind: CommandKind.CycleTab, by: by })
		},
		CommandKind.MoveTab => {
			const by = try r.i32();
			Result.ok({ kind: CommandKind.MoveTab, by: by })
		},
		CommandKind.RenameTab => {
			const id = try r.tab();
			const title = try r.optionalText();
			Result.ok({ kind: CommandKind.RenameTab, tab: id, title: title })
		},
		CommandKind.Split => {
			const id = try r.pane();
			const along = try r.axis();
			const before = splitsBefore(r.version) ? try r.flag() : false;
			Result.ok({ kind: CommandKind.Split, pane: id, axis: along, before: before })
		},
		CommandKind.ClosePane => {
			const id = try r.pane();
			Result.ok({ kind: CommandKind.ClosePane, pane: id })
		},
		CommandKind.SwapPanes => {
			if (!swapsPanes(r.version)) { return Result.err(ProtocolError.UnknownCommand); }
			const id = try r.pane();
			const active = try r.pane();
			Result.ok({ kind: CommandKind.SwapPanes, pane: id, active: active })
		},
		CommandKind.FocusPane => {
			const id = try r.pane();
			Result.ok({ kind: CommandKind.FocusPane, pane: id })
		},
		CommandKind.FocusDirection => {
			const d = try r.direction();
			const from = focusesFrom(r.version) ? try r.optionalPane() : null;
			Result.ok({ kind: CommandKind.FocusDirection, direction: d, from: from })
		},
		CommandKind.CyclePane => {
			const by = try r.i32();
			Result.ok({ kind: CommandKind.CyclePane, by: by })
		},
		CommandKind.Resize => {
			const d = try r.direction();
			const cells = try r.i32();
			Result.ok({ kind: CommandKind.Resize, direction: d, cells: cells })
		},
		CommandKind.MoveDivider => {
			const id = try r.pane();
			const along = try r.axis();
			const by = try r.i32();
			Result.ok({
				kind: CommandKind.MoveDivider,
				pane: id,
				axis: along,
				by: by,
			})
		},
		CommandKind.ToggleZoom => Result.ok({ kind: CommandKind.ToggleZoom }),
		CommandKind.Fit => Result.ok({ kind: CommandKind.Fit }),
	};
}

function event(this r: Reader): Result<WorkspaceEvent, ProtocolError> {
	const kind = try code(EVENT_KINDS, try r.u8(), ProtocolError.UnknownEvent);
	return match (kind) {
		EventKind.PaneClosed => {
			const id = try r.pane();
			Result.ok({ kind: EventKind.PaneClosed, pane: id })
		},
		EventKind.TabsChanged => {
			const n = try r.count();
			const tabs: TabEntry[] = [];
			for (let i: int32 = 0; i < n; i++) {
				const id = try r.tab();
				const title = try r.optionalText();
				tabs.push({ id: id, title: title });
			}
			const active = try r.optionalTab();
			Result.ok({ kind: EventKind.TabsChanged, tabs: tabs, active: active })
		},
		EventKind.PaneOpened => {
			const id = try r.pane();
			const owner = try r.tab();
			const origin = try r.optionalPane();
			const placed = try r.rect();
			Result.ok({
				kind: EventKind.PaneOpened,
				pane: id,
				tab: owner,
				origin: origin,
				rect: placed,
			})
		},
		EventKind.PaneResized => {
			const id = try r.pane();
			const placed = try r.rect();
			Result.ok({ kind: EventKind.PaneResized, pane: id, rect: placed })
		},
		EventKind.ZoomChanged => {
			const owner = try r.tab();
			const id = try r.optionalPane();
			Result.ok({ kind: EventKind.ZoomChanged, tab: owner, pane: id })
		},
		EventKind.FocusChanged => {
			const id = try r.pane();
			Result.ok({ kind: EventKind.FocusChanged, pane: id })
		},
		EventKind.WorkspaceEmpty => Result.ok({ kind: EventKind.WorkspaceEmpty }),
	};
}

function layout(this r: Reader): Result<Message, ProtocolError> {
	const sessionCount = try r.count();
	const sessions: Session[] = [];
	for (let i: int32 = 0; i < sessionCount; i++) {
		const id = try r.session();
		const name = try r.text();
		const active = try r.optionalTab();
		const cols = try r.i32();
		const rows = try r.i32();
		if ((name != "" && name.trim() == "") || cols < 1 || rows < 1 ||
			sessions.some((s: Session): boolean => s.id == id)) {
			return Result.err(ProtocolError.InvalidSession);
		}
		sessions.push({ id: id, name: name, active: active, cols: cols, rows: rows });
	}
	const tabCount = try r.count();
	const tabs: Tab[] = [];
	for (let i: int32 = 0; i < tabCount; i++) {
		const id = try r.tab();
		const session = try r.session();
		const title = try r.optionalText();
		const root = try r.node(1);
		const focused = try r.pane();
		const zoomed = try r.optionalPane();
		if (!sessions.some((s: Session): boolean => s.id == session) ||
			tabs.some((t: Tab): boolean => t.id == id)) {
			return Result.err(ProtocolError.InvalidSession);
		}
		tabs.push({
			id: id, session: session, title: title,
			root: root, focused: focused, zoomed: zoomed,
		});
	}
	for (const s of sessions) {
		const active = s.active;
		if (active === null || !tabs.some((t: Tab): boolean => t.session == s.id && t.id == active)) {
			return Result.err(ProtocolError.InvalidSession);
		}
	}
	const active = try r.optionalTab();
	if (active !== null && !tabs.some((t: Tab): boolean => t.id == active)) {
		return Result.err(ProtocolError.InvalidSession);
	}
	const contextCount = try r.count();
	const contexts: PaneContext[] = [];
	for (let i: int32 = 0; i < contextCount; i++) {
		const context = try r.context();
		if (contexts.some((c: PaneContext): boolean => c.pane == context.pane) ||
			!tabs.some((t: Tab): boolean => t.root.panes().some(
				(p: Pane): boolean => p.id == context.pane))) {
			return Result.err(ProtocolError.InvalidContext);
		}
		contexts.push(context);
	}
	return Result.ok({
		kind: MessageKind.Layout, sessions: sessions, tabs: tabs,
		active: active, contexts: contexts,
	});
}

function context(this r: Reader): Result<PaneContext, ProtocolError> {
	const pane = try r.pane();
	const cwd = try r.text();
	const root = try r.text();
	const folder = try r.text();
	const repo = try r.text();
	const branch = try r.text();
	const error = try r.text();
	const count = try r.count();
	if (count > MAX_PROGRAM_REPORTS) {
		return Result.err(ProtocolError.InvalidContext);
	}
	const programs: ProgramReport[] = [];
	for (let i: int32 = 0; i < count; i++) {
		const id = try r.text();
		const state = try r.i32();
		const need = try r.i32();
		const progress = try r.i32();
		const app = try r.text();
		const title = try r.text();
		const message = try r.text();
		if (state < 0 || state > (ProgramState.Error as int32) ||
			need < 0 || need > (ProgramNeed.Auth as int32) ||
			progress < -1 || progress > 100 ||
			(state != (ProgramState.Blocked as int32) && need != 0) ||
			(state != (ProgramState.Working as int32) &&
				state != (ProgramState.Blocked as int32) && progress != -1) ||
			programs.some((p: ProgramReport): boolean => p.id == id)) {
			return Result.err(ProtocolError.InvalidContext);
		}
		programs.push({
			id: id, state: state as ProgramState, need: need as ProgramNeed,
			progress: progress, app: app, title: title, message: message,
		});
	}
	const counted = countsSeenTurns(r.version);
	const turns = counted ? try r.u64() : 0 as uint64;
	const seen = counted ? try r.u64() : 0 as uint64;
	const foreground = counted ? try r.texts() : [];
	if (seen > turns || foreground.length > FOREGROUND_WORDS) {
		return Result.err(ProtocolError.InvalidContext);
	}
	const resumes = recordsAgents(r.version) ? try r.text() : "";
	const tracks = tracksUpstream(r.version);
	const upstream = tracks ? try r.text() : "";
	const ahead = tracks ? try r.i32() : 0;
	const behind = tracks ? try r.i32() : 0;
	const syncing = tracks ? try r.flag() : false;
	if (ahead < 0 || behind < 0) { return Result.err(ProtocolError.InvalidContext); }
	return Result.ok({
		pane: pane, cwd: cwd, root: root, folder: folder, repo: repo,
		branch: branch, upstream: upstream, ahead: ahead, behind: behind, syncing: syncing,
		error: error, programs: programs,
		turns: turns, seen: seen, foreground: foreground, resumes: resumes,
	});
}

function screen(this r: Reader): Result<Message, ProtocolError> {
	const id = try r.pane();
	const cols = try r.i32();
	const rows = try r.i32();
	const format = try code(
		SCREEN_FORMATS,
		try r.u8(),
		ProtocolError.UnknownScreenFormat,
	);
	const bytes = try r.blob();
	return Result.ok({
		kind: MessageKind.Screen,
		pane: id,
		cols: cols,
		rows: rows,
		format: format,
		bytes: bytes,
	});
}

function message(
	this r: Reader,
	kind: MessageKind,
): Result<Message, ProtocolError> {
	return match (kind) {
		MessageKind.Hello => {
			const version = try r.u32();
			const role = try code(ROLES, try r.u8(), ProtocolError.UnknownRole);
			const cols = try r.i32();
			const rows = try r.i32();
			const vtBuild = try r.text();
			Result.ok({
				kind: MessageKind.Hello,
				version: version,
				role: role,
				cols: cols,
				rows: rows,
				vtBuild: vtBuild,
			})
		},
		MessageKind.Welcome => {
			const version = try r.u32();
			const pid = try r.i32();
			const vtBuild = try r.text();
			const build = tellsBuild(version) ? try r.text() : "";
			if (sentBuiltAt(version)) { const _builtAt = try r.i64(); }
			const release = tellsRelease(version) ? try r.text() : "";
			Result.ok({
				kind: MessageKind.Welcome,
				version: version,
				serverPid: pid,
				vtBuild: vtBuild,
				build: build,
				release: release,
			})
		},
		MessageKind.Attach => Result.ok({ kind: MessageKind.Attach }),
		MessageKind.Layout => r.layout(),
		MessageKind.Screen => r.screen(),
		MessageKind.Command => {
			const c = try r.command();
			Result.ok({ kind: MessageKind.Command, command: c })
		},
		MessageKind.Event => {
			const e = try r.event();
			Result.ok({ kind: MessageKind.Event, event: e })
		},
		MessageKind.Input => {
			const id = try r.pane();
			const bytes = try r.blob();
			Result.ok({ kind: MessageKind.Input, pane: id, bytes: bytes })
		},
		MessageKind.Output => {
			const id = try r.pane();
			const seq = try r.u64();
			const bytes = try r.blob();
			Result.ok({ kind: MessageKind.Output, pane: id, seq: seq, bytes: bytes })
		},
		MessageKind.Fit => {
			const cols = try r.i32();
			const rows = try r.i32();
			Result.ok({ kind: MessageKind.Fit, cols: cols, rows: rows })
		},
		MessageKind.Exited => {
			const id = try r.pane();
			const exitCode = try r.i32();
			Result.ok({ kind: MessageKind.Exited, pane: id, code: exitCode })
		},
		MessageKind.Failed => {
			const id = try r.pane();
			const reason = try r.text();
			Result.ok({ kind: MessageKind.Failed, pane: id, reason: reason })
		},
		MessageKind.AskBusy => {
			const id = try r.pane();
			Result.ok({ kind: MessageKind.AskBusy, pane: id })
		},
		MessageKind.Busy => {
			const id = try r.pane();
			const busy = try r.flag();
			Result.ok({ kind: MessageKind.Busy, pane: id, busy: busy })
		},
		MessageKind.Refused => {
			const reason = try r.text();
			Result.ok({ kind: MessageKind.Refused, reason: reason })
		},
		MessageKind.Bye => Result.ok({ kind: MessageKind.Bye }),
		MessageKind.Stop => Result.ok({ kind: MessageKind.Stop }),
		MessageKind.AskStatus => Result.ok({ kind: MessageKind.AskStatus }),
		MessageKind.Status => {
			const listeners = try r.texts();
			const clients = try r.texts();
			Result.ok({ kind: MessageKind.Status, listeners: listeners, clients: clients })
		},
		MessageKind.Ping => {
			const nonce = try r.u64();
			const rttMicros = try r.u32();
			Result.ok({ kind: MessageKind.Ping, nonce: nonce, rttMicros: rttMicros })
		},
		MessageKind.Pong => {
			const nonce = try r.u64();
			Result.ok({ kind: MessageKind.Pong, nonce: nonce })
		},
		MessageKind.Proxied => Result.ok({ kind: MessageKind.Proxied }),
		MessageKind.Unseen => {
			const id = try r.pane();
			const unseen = try r.flag();
			Result.ok({ kind: MessageKind.Unseen, pane: id, unseen: unseen })
		},
		MessageKind.Looked => {
			if (!countsSeenTurns(r.version)) {
				return Result.err(ProtocolError.UnknownMessageType);
			}
			const id = try r.pane();
			const turns = try r.u64();
			Result.ok({ kind: MessageKind.Looked, pane: id, turns: turns })
		},
		MessageKind.Agent => {
			if (!recordsAgents(r.version)) {
				return Result.err(ProtocolError.UnknownMessageType);
			}
			const id = try r.pane();
			const agent = try r.text();
			const session = try r.text();
			const args = try r.text();
			Result.ok({ kind: MessageKind.Agent, pane: id, agent: agent, session: session, args: args })
		},
		MessageKind.Sync => {
			if (!tracksUpstream(r.version)) {
				return Result.err(ProtocolError.UnknownMessageType);
			}
			const id = try r.pane();
			Result.ok({ kind: MessageKind.Sync, pane: id })
		},
		MessageKind.Restart => {
			if (!handsOver(r.version)) {
				return Result.err(ProtocolError.UnknownMessageType);
			}
			Result.ok({ kind: MessageKind.Restart })
		},
		MessageKind.Pause => {
			if (!pausesInput(r.version)) {
				return Result.err(ProtocolError.UnknownMessageType);
			}
			Result.ok({ kind: MessageKind.Pause })
		},
		MessageKind.Paused => {
			if (!pausesInput(r.version)) {
				return Result.err(ProtocolError.UnknownMessageType);
			}
			Result.ok({ kind: MessageKind.Paused })
		},
	};
}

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
	const kind = try code(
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
	if (m.kind == MessageKind.Hello && spoken(m.version)) { d.version = m.version; }
	if (m.kind == MessageKind.Welcome && spoken(m.version)) { d.version = m.version; }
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
