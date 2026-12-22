import { SessionId } from "../../workspace/tree";
import { CommandKind } from "../../workspace/workspace";
import { Decoder, MESSAGE_KINDS, create, push } from "./decoder";
import {
	MAX_PAYLOAD_BYTES,
	MAX_TREE_DEPTH,
	MessageKind,
	ProtocolError,
} from "./message";
import { COMMAND_KINDS, EVENT_KINDS } from "./readWorkspace";
import {
	bytesOf,
	decodeAll,
	frame,
	layout,
	messages,
	refusal,
	same,
	stream,
	tab,
} from "./rig";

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
