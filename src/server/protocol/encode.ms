import { PaneId } from "../../workspace/tree";
import { Message, MessageKind, ProtocolError } from "./message";
import {
	PROTOCOL_VERSION,
	introducedIn,
	sentBuiltAt,
	tellsBuild,
	tellsLogin,
	tellsRelease,
} from "./version";
import { layout } from "./writeLayout";
import { command, event } from "./writeWorkspace";
import {
	Writer,
	blob,
	create,
	flag,
	i32,
	i64,
	needsPeer,
	pane,
	sealed,
	text,
	texts,
	u32,
	u64,
	u8,
} from "./writer";

function output(
	this w: Writer,
	id: PaneId,
	seq: uint64,
	bytes: Readonly<Span<uint8>>,
): void {
	w.pane(id);
	w.u64(seq);
	w.blob(bytes);
}

function payload(this w: Writer, m: Message): void {
	match (m.kind) {
		MessageKind.Hello => {
			w.u32(m.version);
			w.u8(m.role as uint8);
			w.i32(m.cols);
			w.i32(m.rows);
			w.text(m.vtBuild);
		},
		MessageKind.Welcome => {
			w.u32(m.version);
			w.i32(m.serverPid);
			w.text(m.vtBuild);
			if (tellsBuild(m.version)) { w.text(m.build); }
			if (sentBuiltAt(m.version)) { w.i64(0); }
			if (tellsRelease(m.version)) { w.text(m.release); }
			if (tellsLogin(m.version)) { w.u32(m.login); }
		},
		MessageKind.Attach => {},
		MessageKind.Layout => {
			w.layout(m.sessions, m.tabs, m.active, m.contexts);
		},
		MessageKind.Screen => {
			w.pane(m.pane);
			w.i32(m.cols);
			w.i32(m.rows);
			w.u8(m.format as uint8);
			w.blob(m.bytes);
		},
		MessageKind.Command => w.command(m.command),
		MessageKind.Event => w.event(m.event),
		MessageKind.Input => {
			w.pane(m.pane);
			w.blob(m.bytes);
		},
		MessageKind.Output => w.output(m.pane, m.seq, m.bytes),
		MessageKind.Fit => {
			w.i32(m.cols);
			w.i32(m.rows);
		},
		MessageKind.Exited => {
			w.pane(m.pane);
			w.i32(m.code);
		},
		MessageKind.Failed => {
			w.pane(m.pane);
			w.text(m.reason);
		},
		MessageKind.AskBusy => w.pane(m.pane),
		MessageKind.Busy => {
			w.pane(m.pane);
			w.flag(m.busy);
		},
		MessageKind.Refused => w.text(m.reason),
		MessageKind.Bye => {},
		MessageKind.Stop => {},
		MessageKind.AskStatus => {},
		MessageKind.Status => {
			w.texts(m.listeners);
			w.texts(m.clients);
		},
		MessageKind.Ping => {
			w.u64(m.nonce);
			w.u32(m.rttMicros);
		},
		MessageKind.Pong => w.u64(m.nonce),
		MessageKind.Proxied => {},
		MessageKind.Unseen => {
			w.pane(m.pane);
			w.flag(m.unseen);
		},
		MessageKind.Looked => {
			w.pane(m.pane);
			w.u64(m.turns);
		},
		MessageKind.Agent => {
			w.pane(m.pane);
			w.text(m.agent);
			w.text(m.session);
			w.text(m.args);
		},
		MessageKind.Sync => w.pane(m.pane),
		MessageKind.Restart => {},
		MessageKind.Pause => {},
		MessageKind.Paused => {},
		MessageKind.Resume => {
			w.pane(m.pane);
			w.texts(m.command);
		},
		MessageKind.AskForeground => w.pane(m.pane),
		MessageKind.Foreground => {
			w.pane(m.pane);
			w.texts(m.words);
		},
	}
}

export function encode(
	m: Message,
	version: uint32 = PROTOCOL_VERSION,
): Result<uint8[], ProtocolError> {
	const w = Writer.create(m.kind, version);
	w.needsPeer(introducedIn(m.kind));
	w.payload(m);
	return w.sealed();
}

export function encodeOutput(
	id: PaneId,
	seq: uint64,
	bytes: Readonly<Span<uint8>>,
): Result<uint8[], ProtocolError> {
	const w = Writer.create(MessageKind.Output, PROTOCOL_VERSION);
	w.output(id, seq, bytes);
	return w.sealed();
}
