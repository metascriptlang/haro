import { Axis, Node, NodeKind, SessionId } from "../../workspace/tree";
import { CommandKind, Direction, EventKind } from "../../workspace/workspace";
import { MESSAGE_KINDS } from "./decoder";
import { encode, encodeOutput } from "./encode";
import {
	HEADER_BYTES,
	MAX_PAYLOAD_BYTES,
	MAX_SCREEN_BYTES,
	MAX_TREE_DEPTH,
	Message,
	MessageKind,
	ProtocolError,
	Role,
	ScreenFormat,
	screenFormat,
} from "./message";
import { ROLES, SCREEN_FORMATS } from "./readMessage";
import {
	AXES,
	COMMAND_KINDS,
	DIRECTIONS,
	EVENT_KINDS,
	NODE_KINDS,
} from "./readWorkspace";
import {
	FOURTH_TAB,
	NO_TITLE,
	TITLE,
	bytesOf,
	commands,
	decodeAll,
	events,
	layout,
	messages,
	pane,
	rect,
	same,
	screens,
	tab,
} from "./rig";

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

test "each decode table lists its enum in ordinal order" {
	for (let i: int32 = 0; i < MESSAGE_KINDS.length; i++) {
		assert MESSAGE_KINDS[i] as int32 == i;
	}
	assert MESSAGE_KINDS.length == (MessageKind.Foreground as int32) + 1;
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

test "an output written from a view is the encoded Output, and a 1 MiB one decodes from 64 KiB chunks" {
	let bytes: Vec<uint8> = [];
	for (let i: int32 = 0; i < 1024 * 1024; i++) {
		bytes.push((i % 251) as uint8);
	}
	const viewed = encodeOutput(pane(3), 9, bytes);
	const message: Message = {
		kind: MessageKind.Output,
		pane: pane(3),
		seq: 9,
		bytes: [...bytes],
	};
	assert viewed.ok;
	if (!viewed.ok) { return; }
	assert same(viewed.value, bytesOf(message));
	const back = decodeAll(viewed.value, 64 * 1024);
	assert back.length == 1 && same(bytesOf(back[0]), viewed.value);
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

test "a native screen is chosen only for the same named vt build" {
	assert screenFormat("b1", "b1") == ScreenFormat.Native;
	assert screenFormat("b1", "b2") == ScreenFormat.VtBytes;
	assert screenFormat("", "") == ScreenFormat.VtBytes;
}
