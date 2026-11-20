import { CommandKind, Workspace, apply, create } from "../workspace/workspace";
import { PaneId } from "../workspace/tree";
import { PaneContext, empty } from "../workspace/paneContext";
import { ProgramNeed, ProgramState } from "../vt/programStatus";
import {
	Decoder, HEADER_BYTES, Message, MessageKind, OLDEST_PROTOCOL, ProtocolError,
	create, encode, push,
} from "./protocol";

function layout(): Message {
	const made = Workspace.create({ cols: 1, rows: 1 });
	if (!made.ok) { throw new Error("workspace creation failed"); }
	const w = made.value;
	const opened = w.apply({ kind: CommandKind.NewTab }, 80, 24);
	if (!opened.ok) { throw new Error("tab creation failed"); }
	let context = PaneContext.empty(w.tabs[0].focused);
	context.cwd = "/workspace/subdirectory";
	context.root = "/workspace";
	context.folder = "workspace";
	context.repo = "repository";
	context.branch = "topic";
	context.programs = [{
		id: "task", state: ProgramState.Blocked, need: ProgramNeed.Question,
		progress: 57, app: "build", title: "Bản dựng", message: "Which target?",
	}];
	return {
		kind: MessageKind.Layout, sessions: w.sessions, tabs: w.tabs,
		active: w.active, contexts: [context],
	};
}

function decoded(m: Message): Result<Message[], ProtocolError> {
	const bytes = encode(m);
	if (!bytes.ok) { return Result.err(bytes.error); }
	return Decoder.create().push(bytes.value);
}

test "Layout preserves automatic naming, checkout context and complete program reports" {
	const got = decoded(layout());
	assert got.ok;
	if (!got.ok) { return; }
	assert got.value.length == 1;
	const m = got.value[0];
	assert m.kind == MessageKind.Layout;
	if (m.kind != MessageKind.Layout) { return; }
	assert m.sessions[0].name == "";
	assert m.contexts.length == 1;
	const c = m.contexts[0];
	assert c.cwd == "/workspace/subdirectory" && c.root == "/workspace";
	assert c.folder == "workspace" && c.repo == "repository";
	assert c.branch == "topic" && c.error == "";
	assert c.programs.length == 1;
	const p = c.programs[0];
	assert p.id == "task" && p.state == ProgramState.Blocked;
	assert p.need == ProgramNeed.Question && p.progress == 57;
	assert p.app == "build" && p.title == "Bản dựng";
	assert p.message == "Which target?";
}

test "Layout refuses foreign and repeated pane contexts" {
	let m = layout();
	if (m.kind != MessageKind.Layout) { throw new Error("expected Layout"); }
	const first = m.contexts[0];
	m.contexts[0].pane = 999 as PaneId;
	let got = decoded(m);
	assert !got.ok && got.error == ProtocolError.InvalidContext;
	m.contexts = [first, first];
	got = decoded(m);
	assert !got.ok && got.error == ProtocolError.InvalidContext;
}

test "Layout refuses invalid report states, progress, needs and duplicate ids" {
	let m = layout();
	if (m.kind != MessageKind.Layout) { throw new Error("expected Layout"); }
	const original = m.contexts[0].programs[0];
	const encoded = encode(m);
	assert encoded.ok;
	if (!encoded.ok) { return; }
	let bytes = encoded.value;
	let reportStateOffset: int32 = -1;
	for (let i = HEADER_BYTES; i + 7 < bytes.length; i++) {
		if (bytes[i] == 0x74 && bytes[i + 1] == 0x61 &&
			bytes[i + 2] == 0x73 && bytes[i + 3] == 0x6b) {
			reportStateOffset = i + 4;
			break;
		}
	}
	assert reportStateOffset >= 0;
	bytes[reportStateOffset + 3] = 99;
	let got = Decoder.create().push(bytes);
	assert !got.ok && got.error == ProtocolError.InvalidContext;
	m.contexts[0].programs[0] = { ...original, progress: 101 };
	got = decoded(m);
	assert !got.ok && got.error == ProtocolError.InvalidContext;
	m.contexts[0].programs[0] = { ...original, state: ProgramState.Idle };
	got = decoded(m);
	assert !got.ok && got.error == ProtocolError.InvalidContext;
	m.contexts[0].programs = [original, original];
	got = decoded(m);
	assert !got.ok && got.error == ProtocolError.InvalidContext;
}

test "Layout carries seen turns only to a peer that counts them" {
	let m = layout();
	if (m.kind != MessageKind.Layout) { throw new Error("not a layout"); }
	m.contexts[0].turns = 3;
	m.contexts[0].seen = 2;
	const got = decoded(m);
	assert got.ok;
	if (got.ok && got.value[0].kind == MessageKind.Layout) {
		assert got.value[0].contexts[0].turns == 3;
		assert got.value[0].contexts[0].seen == 2;
	}
	const older = encode(m, OLDEST_PROTOCOL);
	assert older.ok;
	if (older.ok) {
		const d = Decoder.create();
		d.version = OLDEST_PROTOCOL;
		const back = d.push(older.value);
		assert back.ok;
		if (back.ok && back.value[0].kind == MessageKind.Layout) {
			assert back.value[0].contexts[0].turns == 0;
			assert back.value[0].contexts[0].seen == 0;
		}
	}
	m.contexts[0].seen = 4;
	const ahead = decoded(m);
	assert !ahead.ok && ahead.error == ProtocolError.InvalidContext;
}
