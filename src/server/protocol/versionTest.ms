import { Axis } from "../../workspace/tree";
import { CommandKind, Direction } from "../../workspace/workspace";
import { Decoder, create, push } from "./decoder";
import { encode } from "./encode";
import { Message, MessageKind, ProtocolError, Role } from "./message";
import { commands, messages, pane, withContext } from "./rig";
import {
	OLDEST_PROTOCOL,
	PROTOCOL_VERSION,
	countsSeenTurns,
	greet,
	recordsAgents,
	refusesVersion,
	tracksUpstream,
} from "./version";

test "a server reads an older window's split as one made after its pane, and a window cannot ask an older server for one before" {
	const after: Message = {
		kind: MessageKind.Command,
		command: {
			kind: CommandKind.Split,
			pane: pane(5),
			axis: Axis.Stacked,
			before: false,
		},
	};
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
			assert m.kind == MessageKind.Command &&
				m.command.kind == CommandKind.Split;
			if (
				m.kind == MessageKind.Command && m.command.kind == CommandKind.Split
			) {
				assert !m.command.before && m.command.axis == Axis.Stacked;
			}
		}
	}
	const before = encode(
		{
			kind: MessageKind.Command,
			command: {
				kind: CommandKind.Split,
				pane: pane(5),
				axis: Axis.Stacked,
				before: true,
			},
		},
		OLDEST_PROTOCOL,
	);
	assert !before.ok && before.error == ProtocolError.NewerThanPeer;
}

test "a focus move from a named pane reaches a current server, and a window cannot ask an older server for one" {
	const plain: Message = {
		kind: MessageKind.Command,
		command: {
			kind: CommandKind.FocusDirection,
			direction: Direction.Up,
			from: null,
		},
	};
	const older = encode(plain, OLDEST_PROTOCOL);
	assert older.ok;
	if (older.ok) {
		const d = Decoder.create();
		d.version = OLDEST_PROTOCOL;
		const back = d.push(older.value);
		assert back.ok;
		if (back.ok) {
			const m = back.value[0];
			assert m.kind == MessageKind.Command &&
				m.command.kind == CommandKind.FocusDirection;
			if (
				m.kind == MessageKind.Command &&
				m.command.kind == CommandKind.FocusDirection
			) {
				assert m.command.direction == Direction.Up && m.command.from === null;
			}
		}
	}
	const named = encode(
		{
			kind: MessageKind.Command,
			command: {
				kind: CommandKind.FocusDirection,
				direction: Direction.Up,
				from: pane(3),
			},
		},
		OLDEST_PROTOCOL,
	);
	assert !named.ok && named.error == ProtocolError.NewerThanPeer;
}

test "commands retain their wire format except at their negotiated version boundaries" {
	for (const m of messages()) {
		if (
			m.kind == MessageKind.Looked ||
			m.kind == MessageKind.Agent ||
			m.kind == MessageKind.Sync ||
			m.kind == MessageKind.Restart ||
			m.kind == MessageKind.Pause ||
			m.kind == MessageKind.Paused ||
			m.kind == MessageKind.Resume ||
			m.kind == MessageKind.AskForeground ||
			m.kind == MessageKind.Foreground
		) {
			continue;
		}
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
		if (c.kind == CommandKind.Split || c.kind == CommandKind.FocusDirection) {
			continue;
		}
		const older = encode(
			{ kind: MessageKind.Command, command: c },
			OLDEST_PROTOCOL,
		);
		const newer = encode(
			{ kind: MessageKind.Command, command: c },
			PROTOCOL_VERSION,
		);
		assert older.ok && newer.ok;
		if (older.ok && newer.ok) {
			assert older.value.length == newer.value.length, c.kind.toString();
		}
	}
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
			assert tracksUpstream(v) ==
				(c.upstream == "origin/b" &&
					c.ahead == 2 &&
					c.behind == 5 &&
					c.syncing);
		}
	}
}

test "a decoder follows the version a Hello or a Welcome settles, for the frames behind it in the same read" {
	const older = OLDEST_PROTOCOL;
	assert older < PROTOCOL_VERSION;
	const hello: Message = {
		kind: MessageKind.Hello,
		version: older,
		role: Role.Window,
		cols: 80,
		rows: 24,
		vtBuild: "b",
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
	if (hello.kind == MessageKind.Refused) {
		assert refusesVersion(hello.reason);
	}
	assert !refusesVersion("malformed stream: TrailingBytes");
}

test "a hello of another version is refused and this version welcomed" {
	const older = greet(OLDEST_PROTOCOL, 77, "b1");
	assert older.kind == MessageKind.Welcome;
	if (older.kind == MessageKind.Welcome) {
		assert older.version == OLDEST_PROTOCOL;
	}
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
	const record: Message = {
		kind: MessageKind.Agent,
		pane: pane(3),
		agent: "pi",
		session: "",
		args: "",
	};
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

test "a restart is refused toward a server older than protocol 13" {
	const restart: Message = { kind: MessageKind.Restart };
	const older = encode(restart, 12);
	assert !older.ok && older.error == ProtocolError.NewerThanPeer;
	const newer = encode(restart, PROTOCOL_VERSION);
	assert newer.ok;
	if (newer.ok) {
		const d = Decoder.create();
		d.version = 12;
		const back = d.push(newer.value);
		assert !back.ok && back.error == ProtocolError.UnknownMessageType;
	}
}

test "a pause and its answer are refused toward a peer older than protocol 14" {
	for (const m of [
		{ kind: MessageKind.Pause } as Message,
		{ kind: MessageKind.Paused } as Message,
	]) {
		const older = encode(m, 13);
		assert !older.ok &&
			older.error == ProtocolError.NewerThanPeer, m.kind.toString();
		const newer = encode(m, PROTOCOL_VERSION);
		assert newer.ok;
		if (newer.ok) {
			const d = Decoder.create();
			d.version = 13;
			const back = d.push(newer.value);
			assert !back.ok &&
				back.error == ProtocolError.UnknownMessageType, m.kind.toString();
		}
	}
}

test "a Welcome names the server's build from protocol 11 and its release from 15, and an older one reads as neither" {
	const current = encode(
		greet(PROTOCOL_VERSION, 7, "vt", "4f64f0a1b2c3", "0.2.0"),
		PROTOCOL_VERSION,
	);
	assert current.ok;
	if (current.ok) {
		const got = Decoder.create().push(current.value);
		assert got.ok && got.value.length == 1;
		if (got.ok) {
			const w = got.value[0];
			assert w.kind == MessageKind.Welcome &&
				w.build == "4f64f0a1b2c3" &&
				w.release == "0.2.0";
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
				assert w.kind == MessageKind.Welcome &&
					w.build == "4f64f0a1b2c3" &&
					w.release == "", `${v}`;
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
