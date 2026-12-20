import {
	Axis,
	CellRect,
	Node,
	NodeKind,
	PaneId,
	SessionId,
	TabId,
} from "../workspace/tree";
import {
	CommandKind,
	Direction,
	EventKind,
	TabEntry,
	WorkspaceCommand,
	WorkspaceEvent,
} from "../workspace/workspace";
import {
	AXES,
	COMMAND_KINDS,
	DIRECTIONS,
	Decoder,
	EVENT_KINDS,
	HEADER_BYTES,
	MAX_PAYLOAD_BYTES,
	MAX_SCREEN_BYTES,
	MAX_TREE_DEPTH,
	MESSAGE_KINDS,
	Message,
	MessageKind,
	OLDEST_PROTOCOL,
	NODE_KINDS,
	PACKED,
	PACK_AT_BYTES,
	PROTOCOL_VERSION,
	ProtocolError,
	ROLES,
	Role,
	SCREEN_FORMATS,
	ScreenFormat,
	countsSeenTurns,
	recordsAgents,
	tracksUpstream,
	create,
	encode,
	encodeOutput,
	greet,
	packed,
	refusesVersion,
	push,
	screenFormat,
} from "./protocol";
import { deflateRaw } from "std/compress/deflate";
import { append } from "../pty/bytes";

// msc card 2026-11-04-literal-into-nullable-variant-field-dies-at-clang:
// a non-null value in a variant's nullable field fails in the C compiler.
const TITLE: string | null = "logs \u{e9}\u{1f680}";
const NO_TITLE: string | null = null;
const SECOND_TAB: TabId | null = 2 as TabId;
const FOURTH_TAB: TabId | null = 4 as TabId;
const FIRST_PANE: PaneId | null = 1 as PaneId;
const THIRD_PANE: PaneId | null = 3 as PaneId;

function pane(n: int32): PaneId {
	return n as PaneId;
}

function tab(n: int32): TabId {
	return n as TabId;
}

function rect(x: int32, y: int32, cols: int32, rows: int32): CellRect {
	return { x: x, y: y, cols: cols, rows: rows };
}

function bytesOf(m: Message): uint8[] {
	const encoded = encode(m);
	if (!encoded.ok) { throw new Error(`encode refused: ${encoded.error}`); }
	return encoded.value;
}

function same(a: uint8[], b: uint8[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

function decodeAll(stream: uint8[], step: int32): Message[] {
	const d = Decoder.create();
	const out: Message[] = [];
	for (let at: int32 = 0; at < stream.length; at += step) {
		const end = Math.min(at + step, stream.length);
		const got = d.push(stream.slice(at, end));
		if (!got.ok) { throw new Error(`decode refused: ${got.error}`); }
		for (const m of got.value) { out.push(m); }
	}
	if (d.pending.length != 0) { throw new Error("bytes left undecoded"); }
	return out;
}

function roundTrips(m: Message): Message {
	const bytes = bytesOf(m);
	const back = decodeAll(bytes, bytes.length);
	if (back.length != 1 || back[0].kind != m.kind) {
		throw new Error(`${m.kind} did not decode to one ${m.kind}`);
	}
	if (!same(bytesOf(back[0]), bytes)) {
		throw new Error(`${m.kind} changed on its round trip`);
	}
	return back[0];
}

function refusal(stream: uint8[]): ProtocolError | null {
	const got = Decoder.create().push(stream);
	return got.ok ? null : got.error;
}

function frame(kind: uint8, payload: uint8[]): uint8[] {
	const n = payload.length as uint32;
	const out: uint8[] = [
		((n >> 24) & 0xff) as uint8,
		((n >> 16) & 0xff) as uint8,
		((n >> 8) & 0xff) as uint8,
		(n & 0xff) as uint8,
		kind,
	];
	for (const b of payload) { out.push(b); }
	return out;
}

function tree(): Node {
	return {
		kind: NodeKind.Split,
		split: {
			axis: Axis.SideBySide,
			ratio: 0.3125,
			first: {
				kind: NodeKind.Pane,
				pane: {
					id: pane(1),
					origin: null,
					focusedAt: -9007199254740993,
					rect: rect(0, 0, 25, 24),
				},
			},
			second: {
				kind: NodeKind.Split,
				split: {
					axis: Axis.Stacked,
					ratio: 1,
					first: {
						kind: NodeKind.Pane,
						pane: {
							id: pane(2),
							origin: pane(1),
							focusedAt: 7,
							rect: rect(26, 0, 55, 12),
						},
					},
					second: {
						kind: NodeKind.Pane,
						pane: {
							id: pane(-3),
							origin: pane(2),
							focusedAt: 9223372036854775807,
							rect: rect(26, 13, 55, 11),
						},
					},
				},
			},
		},
	};
}

function layout(): Message {
	return {
		kind: MessageKind.Layout,
		contexts: [],
		sessions: [
			{ id: 1 as SessionId, name: "First", active: tab(1), cols: 81, rows: 25 },
			{ id: 2 as SessionId, name: "Build", active: FOURTH_TAB, cols: 80, rows: 24 },
		],
		tabs: [
			{
				id: tab(1),
				session: 1 as SessionId,
				title: TITLE,
				root: tree(),
				focused: pane(2),
				zoomed: pane(2),
			},
			{
				id: tab(4),
				session: 2 as SessionId,
				title: NO_TITLE,
				root: {
					kind: NodeKind.Pane,
					pane: {
						id: pane(9),
						origin: null,
						focusedAt: 0,
						rect: rect(0, 0, 0, 0),
					},
				},
				focused: pane(9),
				zoomed: null,
			},
		],
		active: FOURTH_TAB,
	};
}

function screens(): Message[] {
	return [
		{
			kind: MessageKind.Screen,
			pane: pane(1),
			cols: 25,
			rows: 24,
			format: ScreenFormat.VtBytes,
			bytes: [27, 91, 72, 0, 255],
		},
		{
			kind: MessageKind.Screen,
			pane: pane(9),
			cols: 80,
			rows: 24,
			format: ScreenFormat.Native,
			bytes: [],
		},
	];
}

function commands(): WorkspaceCommand[] {
	return [
		{ kind: CommandKind.NewTab },
		{ kind: CommandKind.CloseTab, tab: tab(3) },
		{ kind: CommandKind.GotoTab, index: -1 },
		{ kind: CommandKind.CycleTab, by: -2147483648 },
		{ kind: CommandKind.MoveTab, by: 2147483647 },
		{ kind: CommandKind.RenameTab, tab: tab(2), title: TITLE },
		{ kind: CommandKind.RenameTab, tab: tab(2), title: NO_TITLE },
		{ kind: CommandKind.Split, pane: pane(5), axis: Axis.Stacked, before: false },
		{ kind: CommandKind.Split, pane: pane(5), axis: Axis.SideBySide, before: true },
		{ kind: CommandKind.ClosePane, pane: pane(6) },
		{ kind: CommandKind.FocusPane, pane: pane(7) },
		{ kind: CommandKind.FocusDirection, direction: Direction.Down, from: null },
		{ kind: CommandKind.FocusDirection, direction: Direction.Left, from: pane(9) },
		{ kind: CommandKind.CyclePane, by: -1 },
		{ kind: CommandKind.Resize, direction: Direction.Left, cells: 3 },
		{
			kind: CommandKind.MoveDivider,
			pane: pane(8),
			axis: Axis.SideBySide,
			by: -4,
		},
		{ kind: CommandKind.ToggleZoom },
		{ kind: CommandKind.SwapPanes, pane: 1 as PaneId, active: 2 as PaneId },
		{ kind: CommandKind.Fit },
		{ kind: CommandKind.NewSession, name: NO_TITLE },
		{ kind: CommandKind.NewSession, name: TITLE },
		{ kind: CommandKind.SelectSession, session: 2 as SessionId },
		{ kind: CommandKind.RenameSession, session: 2 as SessionId, name: "Build" },
		{ kind: CommandKind.SelectTab, tab: tab(4) },
	];
}

function events(): WorkspaceEvent[] {
	const entries: TabEntry[] = [
		{ id: tab(1), title: TITLE },
		{ id: tab(2), title: NO_TITLE },
	];
	return [
		{ kind: EventKind.PaneClosed, pane: pane(1) },
		{ kind: EventKind.TabsChanged, tabs: entries, active: SECOND_TAB },
		{ kind: EventKind.TabsChanged, tabs: [], active: null },
		{
			kind: EventKind.PaneOpened,
			pane: pane(3),
			tab: tab(1),
			origin: FIRST_PANE,
			rect: rect(41, 0, 40, 24),
		},
		{
			kind: EventKind.PaneOpened,
			pane: pane(4),
			tab: tab(2),
			origin: null,
			rect: rect(0, 0, 81, 25),
		},
		{ kind: EventKind.PaneResized, pane: pane(3), rect: rect(1, 2, 3, 4) },
		{ kind: EventKind.ZoomChanged, tab: tab(1), pane: THIRD_PANE },
		{ kind: EventKind.ZoomChanged, tab: tab(1), pane: null },
		{ kind: EventKind.FocusChanged, pane: pane(3) },
		{ kind: EventKind.WorkspaceEmpty },
	];
}

function messages(): Message[] {
	return [
		{
			kind: MessageKind.Hello,
			version: PROTOCOL_VERSION,
			role: Role.Cli,
			cols: 81,
			rows: 25,
			vtBuild: "vt 1.2.3+abc \u{e9}",
		},
		{
			kind: MessageKind.Welcome,
			version: PROTOCOL_VERSION,
			serverPid: 4242,
			vtBuild: "",
			build: "4f64f0a1b2c3",
			release: "0.2.0",
		},
		{ kind: MessageKind.Attach },
		layout(),
		screens()[0],
		{ kind: MessageKind.Command, command: commands()[5] },
		{ kind: MessageKind.Event, event: events()[3] },
		{ kind: MessageKind.Input, pane: pane(2), bytes: [3, 0, 255, 10] },
		{
			kind: MessageKind.Output,
			pane: pane(2),
			seq: 18446744073709551615,
			bytes: [27, 93, 48, 59, 7],
		},
		{ kind: MessageKind.Fit, cols: 132, rows: 43 },
		{ kind: MessageKind.Exited, pane: pane(2), code: -9 },
		{ kind: MessageKind.Failed, pane: pane(2), reason: "pty \u{e9} gone" },
		{ kind: MessageKind.AskBusy, pane: pane(3) },
		{ kind: MessageKind.Busy, pane: pane(3), busy: true },
		{ kind: MessageKind.Refused, reason: "nope \u{1f680}" },
		{ kind: MessageKind.Bye },
		{ kind: MessageKind.Stop },
		{ kind: MessageKind.AskStatus },
		{
			kind: MessageKind.Status,
			listeners: ["unix /run/user/1000/haro/haro.sock", "tailnet 100.100.1.1:7681"],
			clients: ["local", "person@example.com on build-1", "\u{e9}"],
		},
		{ kind: MessageKind.Ping, nonce: 18446744073709551615, rttMicros: 4294967295 },
		{ kind: MessageKind.Pong, nonce: 7 },
		{ kind: MessageKind.Proxied },
		{ kind: MessageKind.Unseen, pane: pane(3), unseen: true },
		{ kind: MessageKind.Looked, pane: pane(3), turns: 18446744073709551615 },
		{ kind: MessageKind.Agent, pane: pane(4), agent: "claude", session: "a1-b2", args: "--model opus \u{e9}" },
		{ kind: MessageKind.Sync, pane: pane(4) },
		{ kind: MessageKind.Restart },
		{ kind: MessageKind.Pause },
		{ kind: MessageKind.Paused },
	];
}

function stream(): uint8[] {
	const out: uint8[] = [];
	for (const m of messages()) {
		for (const b of bytesOf(m)) { out.push(b); }
	}
	return out;
}

test "each decode table lists its enum in ordinal order" {
	for (let i: int32 = 0; i < MESSAGE_KINDS.length; i++) {
		assert MESSAGE_KINDS[i] as int32 == i;
	}
	assert MESSAGE_KINDS.length == (MessageKind.Paused as int32) + 1;
	for (let i: int32 = 0; i < COMMAND_KINDS.length; i++) {
		assert COMMAND_KINDS[i] as int32 == i;
	}
	assert COMMAND_KINDS.length == (CommandKind.SwapPanes as int32) + 1;
	for (let i: int32 = 0; i < EVENT_KINDS.length; i++) {
		assert EVENT_KINDS[i] as int32 == i;
	}
	assert EVENT_KINDS.length == (EventKind.WorkspaceEmpty as int32) + 1;
	for (let i: int32 = 0; i < DIRECTIONS.length; i++) {
		assert DIRECTIONS[i] as int32 == i;
	}
	assert DIRECTIONS.length == (Direction.Down as int32) + 1;
	assert ROLES.length == (Role.Cli as int32) + 1;
	assert SCREEN_FORMATS.length == (ScreenFormat.Native as int32) + 1;
	assert SCREEN_FORMATS[1] == ScreenFormat.Native;
	assert ROLES[1] == Role.Cli;
	assert AXES.length == (Axis.Stacked as int32) + 1;
	assert AXES[1] == Axis.Stacked;
	assert NODE_KINDS.length == (NodeKind.Split as int32) + 1;
	assert NODE_KINDS[1] == NodeKind.Split;
}

test "every message kind round trips" {
	const all = messages();
	assert all.length == MESSAGE_KINDS.length;
	for (let i: int32 = 0; i < all.length; i++) {
		assert all[i].kind == MESSAGE_KINDS[i];
		roundTrips(all[i]);
	}
}

test "every workspace command round trips" {
	const all = commands();
	for (const kind of COMMAND_KINDS) {
		let seen = false;
		for (const c of all) { seen = seen || c.kind == kind; }
		assert seen;
	}
	for (const c of all) {
		const back = roundTrips({ kind: MessageKind.Command, command: c });
		if (back.kind == MessageKind.Command) {
			assert back.command.kind == c.kind;
		}
	}
}

test "every workspace event round trips" {
	const all = events();
	for (const kind of EVENT_KINDS) {
		let seen = false;
		for (const e of all) { seen = seen || e.kind == kind; }
		assert seen;
	}
	for (const e of all) {
		const back = roundTrips({ kind: MessageKind.Event, event: e });
		if (back.kind == MessageKind.Event) { assert back.event.kind == e.kind; }
	}
}

test "a layout keeps its tree, titles and extremes" {
	const back = roundTrips(layout());
	assert back.kind == MessageKind.Layout;
	if (back.kind != MessageKind.Layout) { return; }
	assert back.tabs.length == 2;
	assert back.tabs[0].title == TITLE;
	assert back.tabs[1].title === null;
	const root = back.tabs[0].root;
	assert root.kind == NodeKind.Split;
	if (root.kind == NodeKind.Split) {
		assert root.split.ratio == 0.3125;
		const first = root.split.first;
		assert first.kind == NodeKind.Pane;
		if (first.kind == NodeKind.Pane) {
			assert first.pane.focusedAt == -9007199254740993;
		}
		const inner = root.split.second;
		if (inner.kind == NodeKind.Split) {
			const last = inner.split.second;
			if (last.kind == NodeKind.Pane) {
				assert last.pane.id as int32 == -3;
				assert last.pane.focusedAt == 9223372036854775807;
				assert last.pane.rect == rect(26, 13, 55, 11);
			}
		}
	}
	assert back.active == FOURTH_TAB;
}

test "a screen keeps its pane, size, format and bytes, empty bytes included" {
	const shots = screens();
	const vt = roundTrips(shots[0]);
	assert vt.kind == MessageKind.Screen;
	if (vt.kind == MessageKind.Screen) {
		assert vt.pane == pane(1) && vt.cols == 25 && vt.rows == 24;
		assert vt.format == ScreenFormat.VtBytes;
		assert vt.bytes.length == 5 && vt.bytes[4] == 255;
	}
	const native = roundTrips(shots[1]);
	assert native.kind == MessageKind.Screen;
	if (native.kind == MessageKind.Screen) {
		assert native.format == ScreenFormat.Native;
		assert native.bytes.length == 0;
	}
}

function screenOf(size: int32): Message {
	const bytes: uint8[] = new Array(size);
	return {
		kind: MessageKind.Screen,
		pane: pane(1),
		cols: 1,
		rows: 1,
		format: ScreenFormat.Native,
		bytes: bytes,
	};
}

test "a screen of MAX_SCREEN_BYTES fills the largest frame and one byte more is refused" {
	const fits = encode(screenOf(MAX_SCREEN_BYTES));
	assert fits.ok;
	if (fits.ok) { assert fits.value.length == HEADER_BYTES + MAX_PAYLOAD_BYTES; }
	const over = encode(screenOf(MAX_SCREEN_BYTES + 1));
	assert !over.ok && over.error == ProtocolError.PayloadTooLarge;
}

test "a stream cut anywhere decodes to the same messages" {
	const whole = stream();
	const expected = messages();
	for (const step of [1, 2, 3, 5, 7, 64, whole.length]) {
		const back = decodeAll(whole, step);
		assert back.length == expected.length;
		for (let i: int32 = 0; i < back.length; i++) {
			assert same(bytesOf(back[i]), bytesOf(expected[i]));
		}
	}
}

test "an output written from a view is the encoded Output, and a 1 MiB one decodes from 64 KiB chunks" {
	let bytes: Vec<uint8> = [];
	for (let i: int32 = 0; i < 1024 * 1024; i++) { bytes.push((i % 251) as uint8); }
	const viewed = encodeOutput(pane(3), 9, bytes);
	const message: Message = { kind: MessageKind.Output, pane: pane(3), seq: 9, bytes: [...bytes] };
	assert viewed.ok;
	if (!viewed.ok) { return; }
	assert same(viewed.value, bytesOf(message));
	const back = decodeAll(viewed.value, 64 * 1024);
	assert back.length == 1 && same(bytesOf(back[0]), viewed.value);
}

test "a partial frame yields nothing until its last byte arrives" {
	const bytes = bytesOf({ kind: MessageKind.Fit, cols: 1, rows: 2 });
	const d = Decoder.create();
	const head = d.push(bytes.slice(0, bytes.length - 1));
	assert head.ok && head.value.length == 0;
	const tail = d.push(bytes.slice(bytes.length - 1, bytes.length));
	assert tail.ok && tail.value.length == 1;
}

test "a length over the maximum is refused from its header alone" {
	const n = (MAX_PAYLOAD_BYTES as uint32) + 1;
	const header: uint8[] = [
		((n >> 24) & 0xff) as uint8,
		((n >> 16) & 0xff) as uint8,
		((n >> 8) & 0xff) as uint8,
		(n & 0xff) as uint8,
		MessageKind.Bye as uint8,
	];
	const d = Decoder.create();
	const got = d.push(header);
	assert !got.ok && got.error == ProtocolError.PayloadTooLarge;
	const again = d.push(bytesOf({ kind: MessageKind.Bye }));
	assert !again.ok && again.error == ProtocolError.PayloadTooLarge;
}

test "an unknown message type is refused, not skipped" {
	const unknown = MESSAGE_KINDS.length as uint8;
	const stream = frame(unknown, []);
	for (const b of bytesOf({ kind: MessageKind.Bye })) { stream.push(b); }
	assert refusal(stream) == ProtocolError.UnknownMessageType;
}

test "a malformed payload is refused with the case it breaks" {
	const fit = MessageKind.Fit as uint8;
	assert refusal(frame(fit, [0, 0, 0, 1])) == ProtocolError.PayloadTruncated;
	assert refusal(frame(fit, [0, 0, 0, 1, 0, 0, 0, 2, 9])) ==
		ProtocolError.TrailingBytes;
	const hello = MessageKind.Hello as uint8;
	assert refusal(frame(hello, [0, 0, 0, 1, 2, 0, 0, 0, 1, 0, 0, 0, 1])) ==
		ProtocolError.UnknownRole;
	const screen = MessageKind.Screen as uint8;
	const badFormat: uint8[] = [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 2];
	assert refusal(frame(screen, badFormat)) ==
		ProtocolError.UnknownScreenFormat;
	const command = MessageKind.Command as uint8;
	const unknownCommand = COMMAND_KINDS.length as uint8;
	assert refusal(frame(command, [unknownCommand])) ==
		ProtocolError.UnknownCommand;
	assert refusal(frame(command, [CommandKind.FocusDirection as uint8, 4])) ==
		ProtocolError.UnknownDirection;
	assert refusal(frame(command, [CommandKind.Split as uint8, 0, 0, 0, 1, 2])) ==
		ProtocolError.UnknownAxis;
	const rename = CommandKind.RenameTab as uint8;
	assert refusal(frame(command, [rename, 0, 0, 0, 1, 2])) ==
		ProtocolError.BadPresenceTag;
	const event = MessageKind.Event as uint8;
	assert refusal(frame(event, [EVENT_KINDS.length as uint8])) ==
		ProtocolError.UnknownEvent;
	const refused = MessageKind.Refused as uint8;
	assert refusal(frame(refused, [0, 0, 0, 2, 0xc3, 0x28])) ==
		ProtocolError.MalformedText;
	const busy = MessageKind.Busy as uint8;
	assert refusal(frame(busy, [0, 0, 0, 1, 2])) == ProtocolError.BadPresenceTag;
	const input = MessageKind.Input as uint8;
	assert refusal(frame(input, [0, 0, 0, 1, 0xff, 0xff, 0xff, 0xff])) ==
		ProtocolError.PayloadTruncated;
}

test "a tree with a bad node, ratio or depth is refused" {
	const kind = MessageKind.Layout as uint8;
	const head: uint8[] = [
		0, 0, 0, 1,
		0, 0, 0, 1,
		0, 0, 0, 1, 83,
		1, 0, 0, 0, 1,
		0, 0, 0, 80, 0, 0, 0, 24,
		0, 0, 0, 1,
		0, 0, 0, 1,
		0, 0, 0, 1, 0,
	];
	const badKind: uint8[] = [...head, 2];
	assert refusal(frame(kind, badKind)) == ProtocolError.UnknownNodeKind;
	const nan: uint8[] = [...head, 1, 0, 0x7f, 0xf8, 0, 0, 0, 0, 0, 0];
	assert refusal(frame(kind, nan)) == ProtocolError.RatioOutOfRange;
	const above: uint8[] = [...head, 1, 0, 0x3f, 0xf0, 0, 0, 0, 0, 0, 1];
	assert refusal(frame(kind, above)) == ProtocolError.RatioOutOfRange;
	const half: uint8[] = [1, 0, 0x3f, 0xe0, 0, 0, 0, 0, 0, 0];
	const deep: uint8[] = [...head];
	for (let i: int32 = 0; i < MAX_TREE_DEPTH + 1; i++) {
		for (const b of half) { deep.push(b); }
	}
	assert refusal(frame(kind, deep)) == ProtocolError.TreeTooDeep;
}

function leafOf(id: int32): Node {
	return {
		kind: NodeKind.Pane,
		pane: { id: pane(id), origin: null, focusedAt: 0, rect: rect(0, 0, 1, 1) },
	};
}

function deepTree(depth: int32): Node {
	let n = leafOf(0);
	for (let i: int32 = 1; i < depth; i++) {
		n = {
			kind: NodeKind.Split,
			split: { axis: Axis.Stacked, ratio: 0.5, first: n, second: leafOf(i) },
		};
	}
	return n;
}

function layoutOf(root: Node): Message {
	return {
		kind: MessageKind.Layout,
		contexts: [],
		sessions: [
			{ id: 1 as SessionId, name: "One", active: tab(1), cols: 80, rows: 24 },
		],
		tabs: [
			{
				id: tab(1),
				session: 1 as SessionId,
				title: NO_TITLE,
				root: root,
				focused: pane(0),
				zoomed: null,
			},
		],
		active: null,
	};
}

test "a tree at the depth limit encodes and one level deeper is refused" {
	roundTrips(layoutOf(deepTree(MAX_TREE_DEPTH)));
	const deeper = encode(layoutOf(deepTree(MAX_TREE_DEPTH + 1)));
	assert !deeper.ok && deeper.error == ProtocolError.TreeTooDeep;
}

test "session metadata refuses invalid identities, sizes and ownership" {
	const m = layout();
	assert m.kind == MessageKind.Layout;
	if (m.kind != MessageKind.Layout) { return; }
	m.sessions[0].name = " ";
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.sessions[0].name = "First";
	m.sessions[0].cols = 0;
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.sessions[0].cols = 81;
	m.sessions[0].id = 0 as SessionId;
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.sessions[0].id = 1 as SessionId;
	m.sessions[1].id = 1 as SessionId;
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.sessions[1].id = 2 as SessionId;
	m.tabs[0].session = 99 as SessionId;
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.tabs[0].session = 1 as SessionId;
	m.sessions[0].active = tab(4);
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.sessions[0].active = tab(1);
	m.sessions[0].active = null;
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
	m.sessions[0].active = tab(1);
	m.tabs[1].id = tab(1);
	assert refusal(bytesOf(m)) == ProtocolError.InvalidSession;
}

test "session commands refuse nonpositive session ids" {
	assert refusal(bytesOf({ kind: MessageKind.Command, command: {
		kind: CommandKind.SelectSession, session: 0 as SessionId,
	} })) == ProtocolError.InvalidSession;
	assert refusal(bytesOf({ kind: MessageKind.Command, command: {
		kind: CommandKind.RenameSession, session: -1 as SessionId, name: "Bad",
	} })) == ProtocolError.InvalidSession;
}

test "a server reads an older window's split as one made after its pane, and a window cannot ask an older server for one before" {
	const after: Message = { kind: MessageKind.Command,
		command: { kind: CommandKind.Split, pane: pane(5), axis: Axis.Stacked, before: false } };
	const older = encode(after, OLDEST_PROTOCOL);
	const newer = encode(after, PROTOCOL_VERSION);
	assert older.ok && newer.ok;
	if (older.ok && newer.ok) {
		assert older.value.length + 1 == newer.value.length;
		const d = Decoder.create();
		d.version = OLDEST_PROTOCOL;
		const back = d.push(older.value);
		assert back.ok;
		if (back.ok) {
			const m = back.value[0];
			assert m.kind == MessageKind.Command && m.command.kind == CommandKind.Split;
			if (m.kind == MessageKind.Command && m.command.kind == CommandKind.Split) {
				assert !m.command.before && m.command.axis == Axis.Stacked;
			}
		}
	}
	const before = encode({ kind: MessageKind.Command,
		command: { kind: CommandKind.Split, pane: pane(5), axis: Axis.Stacked, before: true } },
		OLDEST_PROTOCOL);
	assert !before.ok && before.error == ProtocolError.NewerThanPeer;
}

test "a focus move from a named pane reaches a current server, and a window cannot ask an older server for one" {
	const plain: Message = { kind: MessageKind.Command,
		command: { kind: CommandKind.FocusDirection, direction: Direction.Up, from: null } };
	const older = encode(plain, OLDEST_PROTOCOL);
	assert older.ok;
	if (older.ok) {
		const d = Decoder.create();
		d.version = OLDEST_PROTOCOL;
		const back = d.push(older.value);
		assert back.ok;
		if (back.ok) {
			const m = back.value[0];
			assert m.kind == MessageKind.Command && m.command.kind == CommandKind.FocusDirection;
			if (m.kind == MessageKind.Command && m.command.kind == CommandKind.FocusDirection) {
				assert m.command.direction == Direction.Up && m.command.from === null;
			}
		}
	}
	const named = encode({ kind: MessageKind.Command,
		command: { kind: CommandKind.FocusDirection, direction: Direction.Up, from: pane(3) } },
		OLDEST_PROTOCOL);
	assert !named.ok && named.error == ProtocolError.NewerThanPeer;
}

test "commands retain their wire format except at their negotiated version boundaries" {
	for (const m of messages()) {
		if (m.kind == MessageKind.Looked || m.kind == MessageKind.Agent || m.kind == MessageKind.Sync ||
			m.kind == MessageKind.Restart || m.kind == MessageKind.Pause || m.kind == MessageKind.Paused) { continue; }
		const older = encode(m, OLDEST_PROTOCOL);
		const newer = encode(m, PROTOCOL_VERSION);
		assert older.ok && newer.ok;
		if (older.ok && newer.ok) {
			assert older.value.length == newer.value.length, m.kind.toString();
		}
	}
	for (const c of commands()) {
		if (c.kind == CommandKind.SwapPanes) {
			const old = encode({ kind: MessageKind.Command, command: c }, 7);
			assert !old.ok && old.error == ProtocolError.NewerThanPeer;
			continue;
		}
		if (c.kind == CommandKind.Split || c.kind == CommandKind.FocusDirection) { continue; }
		const older = encode({ kind: MessageKind.Command, command: c }, OLDEST_PROTOCOL);
		const newer = encode({ kind: MessageKind.Command, command: c }, PROTOCOL_VERSION);
		assert older.ok && newer.ok;
		if (older.ok && newer.ok) {
			assert older.value.length == newer.value.length, c.kind.toString();
		}
	}
}

function withContext(): Message {
	const m = layout();
	if (m.kind != MessageKind.Layout) { throw new Error("layout() is not a layout"); }
	m.contexts.push({
		pane: pane(2), cwd: "/work", root: "/work", folder: "work", repo: "r", branch: "b",
		upstream: "origin/b", ahead: 2, behind: 5, syncing: true,
		programs: [], turns: 5, seen: 3, foreground: ["vim", "a.txt"], error: "", resumes: "claude",
	});
	return m;
}

test "a layout with contexts decodes in each protocol a server speaks when the decoder speaks it too" {
	for (let v = OLDEST_PROTOCOL; v <= PROTOCOL_VERSION; v++) {
		const bytes = encode(withContext(), v);
		assert bytes.ok, `encode at ${v}`;
		if (!bytes.ok) { continue; }
		const d = Decoder.create();
		d.version = v;
		const got = d.push(bytes.value);
		assert got.ok, `decode at ${v}`;
		if (!got.ok || got.value.length != 1) { continue; }
		const back = got.value[0];
		assert back.kind == MessageKind.Layout;
		if (back.kind == MessageKind.Layout) {
			assert back.contexts.length == 1 && back.contexts[0].cwd == "/work";
			assert countsSeenTurns(v) == (back.contexts[0].turns == 5);
			assert recordsAgents(v) == (back.contexts[0].resumes == "claude");
			const c = back.contexts[0];
			assert tracksUpstream(v) == (c.upstream == "origin/b" && c.ahead == 2 && c.behind == 5 && c.syncing);
		}
	}
}

test "a decoder follows the version a Hello or a Welcome settles, for the frames behind it in the same read" {
	const older = OLDEST_PROTOCOL;
	assert older < PROTOCOL_VERSION;
	const hello: Message = {
		kind: MessageKind.Hello, version: older, role: Role.Window, cols: 80, rows: 24, vtBuild: "b",
	};
	const welcome = greet(older, 7, "b");
	for (const first of [hello, welcome]) {
		const a = encode(first, older);
		const b = encode(withContext(), older);
		assert a.ok && b.ok;
		if (!a.ok || !b.ok) { continue; }
		const got = Decoder.create().push([...a.value, ...b.value]);
		assert got.ok, first.kind.toString();
		if (got.ok) { assert got.value.length == 2; }
	}
}

test "only a refusal of the protocol version is one" {
	const hello = greet(PROTOCOL_VERSION + 1, 77, "b1");
	assert hello.kind == MessageKind.Refused;
	if (hello.kind == MessageKind.Refused) { assert refusesVersion(hello.reason); }
	assert !refusesVersion("malformed stream: TrailingBytes");
}

test "a hello of another version is refused and this version welcomed" {
	const older = greet(OLDEST_PROTOCOL, 77, "b1");
	assert older.kind == MessageKind.Welcome;
	if (older.kind == MessageKind.Welcome) { assert older.version == OLDEST_PROTOCOL; }
	assert greet(OLDEST_PROTOCOL - 1, 77, "b1").kind == MessageKind.Refused;
	const other = greet(PROTOCOL_VERSION + 1, 77, "b1");
	assert other.kind == MessageKind.Refused;
	if (other.kind == MessageKind.Refused) {
		assert other.reason.includes(`${PROTOCOL_VERSION + 1}`);
	}
	const same = greet(PROTOCOL_VERSION, 77, "b1");
	assert same.kind == MessageKind.Welcome;
	if (same.kind == MessageKind.Welcome) {
		assert same.version == PROTOCOL_VERSION;
		assert same.serverPid == 77;
		assert same.vtBuild == "b1";
	}
}

test "a native screen is chosen only for the same named vt build" {
	assert screenFormat("b1", "b1") == ScreenFormat.Native;
	assert screenFormat("b1", "b2") == ScreenFormat.VtBytes;
	assert screenFormat("", "") == ScreenFormat.VtBytes;
}

function lines(count: int32): uint8[] {
	const out: uint8[] = [];
	for (let i: int32 = 0; i < count; i++) {
		for (const b of `line ${i} of a flood\r\n`.asBytes()) { out.push(b); }
	}
	return out;
}

function packedFrame(kind: MessageKind, claimed: uint32, body: uint8[]): uint8[] {
	const payload: uint8[] = [
		((claimed >> 24) & 0xff) as uint8,
		((claimed >> 16) & 0xff) as uint8,
		((claimed >> 8) & 0xff) as uint8,
		(claimed & 0xff) as uint8,
	];
	for (const b of body) { payload.push(b); }
	return frame((kind as uint8) | PACKED, payload);
}

test "an output over 4 KiB packs into a smaller frame that decodes to the same message, a small one stays as it is" {
	const big: Message = { kind: MessageKind.Output, pane: pane(2), seq: 9, bytes: lines(400) };
	const plain = bytesOf(big);
	const squeezed = packed(plain);
	assert squeezed.length < plain.length / 4, `${squeezed.length} of ${plain.length}`;
	assert (squeezed[4] & PACKED) != 0;
	const back = decodeAll(squeezed, 1000);
	assert back.length == 1 && same(bytesOf(back[0]), plain);
	const small = bytesOf({ kind: MessageKind.Output, pane: pane(2), seq: 9, bytes: lines(3) });
	assert small.length < PACK_AT_BYTES && same(packed(small), small);
	const stream: uint8[] = [];
	for (const b of squeezed) { stream.push(b); }
	for (const b of small) { stream.push(b); }
	assert decodeAll(stream, 7).length == 2;
}

test "a packed frame whose deflate is broken, whose length lies or claims too much is refused" {
	const payload = bytesOf({ kind: MessageKind.Output, pane: pane(1), seq: 1, bytes: lines(300) });
	const body = payload[HEADER_BYTES..payload.length].slice();
	const squeezed = deflateRaw(body, 1);
	assert squeezed.ok;
	if (!squeezed.ok) { return; }
	const good: uint8[] = [];
	good.append(squeezed.value);
	assert decodeAll(packedFrame(MessageKind.Output, body.length as uint32, good), 64).length == 1;
	const broken: uint8[] = [0xff, 0xff, 0xff, 0xff, 0xff, 0xff];
	assert refusal(packedFrame(MessageKind.Output, body.length as uint32, broken)) == ProtocolError.BadPacking;
	assert refusal(packedFrame(MessageKind.Output, (body.length - 1) as uint32, good)) == ProtocolError.BadPacking;
	assert refusal(packedFrame(MessageKind.Output, (body.length + 1) as uint32, good)) == ProtocolError.BadPacking;
	assert refusal(packedFrame(MessageKind.Output, (MAX_PAYLOAD_BYTES + 1) as uint32, good)) ==
		ProtocolError.PayloadTooLarge;
	assert refusal(frame((MessageKind.Output as uint8) | PACKED, [0, 0])) == ProtocolError.PayloadTruncated;
}

test "a look is refused toward a server older than seen turns" {
	const look: Message = { kind: MessageKind.Looked, pane: pane(3), turns: 2 };
	const older = encode(look, OLDEST_PROTOCOL);
	assert !older.ok && older.error == ProtocolError.NewerThanPeer;
	const newer = encode(look, PROTOCOL_VERSION);
	assert newer.ok;
	if (newer.ok) {
		const d = Decoder.create();
		d.version = OLDEST_PROTOCOL;
		const back = d.push(newer.value);
		assert !back.ok && back.error == ProtocolError.UnknownMessageType;
	}
}

test "an agent record is refused toward a server older than protocol 9" {
	const record: Message = { kind: MessageKind.Agent, pane: pane(3), agent: "pi", session: "", args: "" };
	const older = encode(record, 8);
	assert !older.ok && older.error == ProtocolError.NewerThanPeer;
	const newer = encode(record, PROTOCOL_VERSION);
	assert newer.ok;
	if (newer.ok) {
		const d = Decoder.create();
		d.version = 8;
		const back = d.push(newer.value);
		assert !back.ok && back.error == ProtocolError.UnknownMessageType;
	}
}

test "a sync is refused toward a server older than protocol 10" {
	const sync: Message = { kind: MessageKind.Sync, pane: pane(3) };
	const older = encode(sync, 9);
	assert !older.ok && older.error == ProtocolError.NewerThanPeer;
	const newer = encode(sync, PROTOCOL_VERSION);
	assert newer.ok;
	if (newer.ok) {
		const d = Decoder.create();
		d.version = 9;
		const back = d.push(newer.value);
		assert !back.ok && back.error == ProtocolError.UnknownMessageType;
	}
}

test "a pause and its answer are refused toward a peer older than protocol 14" {
	for (const m of [{ kind: MessageKind.Pause } as Message, { kind: MessageKind.Paused } as Message]) {
		const older = encode(m, 13);
		assert !older.ok && older.error == ProtocolError.NewerThanPeer, m.kind.toString();
		const newer = encode(m, PROTOCOL_VERSION);
		assert newer.ok;
		if (newer.ok) {
			const d = Decoder.create();
			d.version = 13;
			const back = d.push(newer.value);
			assert !back.ok && back.error == ProtocolError.UnknownMessageType, m.kind.toString();
		}
	}
}

test "a Welcome names the server's build from protocol 11 and its release from 15, and an older one reads as neither" {
	const current = encode(greet(PROTOCOL_VERSION, 7, "vt", "4f64f0a1b2c3", "0.2.0"), PROTOCOL_VERSION);
	assert current.ok;
	if (current.ok) {
		const got = Decoder.create().push(current.value);
		assert got.ok && got.value.length == 1;
		if (got.ok) {
			const w = got.value[0];
			assert w.kind == MessageKind.Welcome && w.build == "4f64f0a1b2c3" && w.release == "0.2.0";
		}
	}
	for (const v of [14 as uint32, 11 as uint32]) {
		const older = encode(greet(v, 7, "vt", "4f64f0a1b2c3", "0.2.0"), v);
		assert older.ok;
		if (older.ok) {
			const got = Decoder.create().push(older.value);
			assert got.ok && got.value.length == 1, `${v}`;
			if (got.ok) {
				const w = got.value[0];
				assert w.kind == MessageKind.Welcome && w.build == "4f64f0a1b2c3" && w.release == "", `${v}`;
			}
		}
	}
	const before = encode(greet(10, 7, "vt", "4f64f0a1b2c3"), 10);
	assert before.ok;
	if (before.ok) {
		const got = Decoder.create().push(before.value);
		assert got.ok && got.value.length == 1;
		if (got.ok) {
			const w = got.value[0];
			assert w.kind == MessageKind.Welcome && w.build == "";
		}
	}
}
