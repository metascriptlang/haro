import {
	Axis,
	CellRect,
	Node,
	NodeKind,
	PaneId,
	SessionId,
	TabId,
} from "../../workspace/tree";
import {
	CommandKind,
	Direction,
	EventKind,
	TabEntry,
	WorkspaceCommand,
	WorkspaceEvent,
} from "../../workspace/workspace";
import { Decoder, create, push } from "./decoder";
import { encode } from "./encode";
import {
	Message,
	MessageKind,
	ProtocolError,
	Role,
	ScreenFormat,
} from "./message";
import { PROTOCOL_VERSION } from "./version";

// msc card 2026-11-04-literal-into-nullable-variant-field-dies-at-clang:
// a non-null value in a variant's nullable field fails in the C compiler.
export const TITLE: string | null = "logs \u{e9}\u{1f680}";
export const NO_TITLE: string | null = null;
const SECOND_TAB: TabId | null = 2 as TabId;
export const FOURTH_TAB: TabId | null = 4 as TabId;
const FIRST_PANE: PaneId | null = 1 as PaneId;
const THIRD_PANE: PaneId | null = 3 as PaneId;

export function pane(n: int32): PaneId {
	return n as PaneId;
}

export function tab(n: int32): TabId {
	return n as TabId;
}

export function rect(x: int32, y: int32, cols: int32, rows: int32): CellRect {
	return { x: x, y: y, cols: cols, rows: rows };
}

export function bytesOf(m: Message): uint8[] {
	const encoded = encode(m);
	if (!encoded.ok) { throw new Error(`encode refused: ${encoded.error}`); }
	return encoded.value;
}

export function same(a: uint8[], b: uint8[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

export function decodeAll(stream: uint8[], step: int32): Message[] {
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

export function layout(): Message {
	return {
		kind: MessageKind.Layout,
		contexts: [],
		sessions: [
			{ id: 1 as SessionId, name: "First", active: tab(1), cols: 81, rows: 25 },
			{
				id: 2 as SessionId,
				name: "Build",
				active: FOURTH_TAB,
				cols: 80,
				rows: 24,
			},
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

export function screens(): Message[] {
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

export function commands(): WorkspaceCommand[] {
	return [
		{ kind: CommandKind.NewTab },
		{ kind: CommandKind.CloseTab, tab: tab(3) },
		{ kind: CommandKind.GotoTab, index: -1 },
		{ kind: CommandKind.CycleTab, by: -2147483648 },
		{ kind: CommandKind.MoveTab, by: 2147483647 },
		{ kind: CommandKind.RenameTab, tab: tab(2), title: TITLE },
		{ kind: CommandKind.RenameTab, tab: tab(2), title: NO_TITLE },
		{
			kind: CommandKind.Split,
			pane: pane(5),
			axis: Axis.Stacked,
			before: false,
		},
		{
			kind: CommandKind.Split,
			pane: pane(5),
			axis: Axis.SideBySide,
			before: true,
		},
		{ kind: CommandKind.ClosePane, pane: pane(6) },
		{ kind: CommandKind.FocusPane, pane: pane(7) },
		{ kind: CommandKind.FocusDirection, direction: Direction.Down, from: null },
		{
			kind: CommandKind.FocusDirection,
			direction: Direction.Left,
			from: pane(9),
		},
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

export function events(): WorkspaceEvent[] {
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

export function messages(): Message[] {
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
			login: 100127,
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
			listeners: [
				"unix /run/user/1000/haro/haro.sock",
				"tailnet 100.100.1.1:7681",
			],
			clients: ["local", "person@example.com on build-1", "\u{e9}"],
		},
		{
			kind: MessageKind.Ping,
			nonce: 18446744073709551615,
			rttMicros: 4294967295,
		},
		{ kind: MessageKind.Pong, nonce: 7 },
		{ kind: MessageKind.Proxied },
		{ kind: MessageKind.Unseen, pane: pane(3), unseen: true },
		{ kind: MessageKind.Looked, pane: pane(3), turns: 18446744073709551615 },
		{
			kind: MessageKind.Agent,
			pane: pane(4),
			agent: "claude",
			session: "a1-b2",
			args: "--model opus \u{e9}",
		},
		{ kind: MessageKind.Sync, pane: pane(4) },
		{ kind: MessageKind.Restart },
		{ kind: MessageKind.Pause },
		{ kind: MessageKind.Paused },
		{
			kind: MessageKind.Resume,
			pane: pane(4),
			command: ["claude", "--resume", "a1-b2", "\u{e9}"],
		},
		{ kind: MessageKind.AskForeground, pane: pane(4) },
		{ kind: MessageKind.Foreground, pane: pane(4), words: ["-zsh"] },
	];
}

export function withContext(): Message {
	const m = layout();
	if (m.kind != MessageKind.Layout) {
		throw new Error("layout() is not a layout");
	}
	m.contexts.push({
		pane: pane(2),
		cwd: "/work",
		root: "/work",
		folder: "work",
		repo: "r",
		branch: "b",
		upstream: "origin/b",
		ahead: 2,
		behind: 5,
		syncing: true,
		programs: [],
		turns: 5,
		seen: 3,
		foreground: ["vim", "a.txt"],
		error: "",
		resumes: "claude",
	});
	return m;
}

export function refusal(stream: uint8[]): ProtocolError | null {
	const got = Decoder.create().push(stream);
	return got.ok ? null : got.error;
}

export function frame(kind: uint8, payload: uint8[]): uint8[] {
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

export function stream(): uint8[] {
	const out: uint8[] = [];
	for (const m of messages()) {
		for (const b of bytesOf(m)) { out.push(b); }
	}
	return out;
}
