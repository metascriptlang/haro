import { exists, readFile, readFileBytes, remove, removeAll, rename, writeFileBytes } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import {
	Decoder,
	MessageKind,
	OLDEST_PROTOCOL,
	PROTOCOL_VERSION,
	create as decoder,
	encode,
	push,
} from "./protocol";
import { PaneContext, empty } from "../workspace/paneContext";
import { CommandKind, DEFAULT_DIVIDER_CELLS, Session, Tab, Workspace, apply, create as createWorkspace } from "../workspace/workspace";
import { Axis, Pane, PaneId, TabId, panes } from "../workspace/tree";
import { recordedCommand } from "./agentRecord";
import { ResumeRecord } from "./resume";
import { replaceFile } from "./replaceFile";
import { append } from "../pty/bytes";

const MAGIC = "haro-workspace\n";

export struct KeptWorkspace {
	sessions: Session[];
	tabs: Tab[];
	active: TabId | null;
	contexts: PaneContext[];
	resumes: ResumeRecord[];
}

function versionBytes(version: uint32): uint8[] {
	return [
		((version >> 24) & 0xff) as uint8, ((version >> 16) & 0xff) as uint8,
		((version >> 8) & 0xff) as uint8, (version & 0xff) as uint8,
	];
}

export function keptBytes(kept: KeptWorkspace): Result<uint8[], string> {
	const frame = encode({
		kind: MessageKind.Layout, sessions: kept.sessions, tabs: kept.tabs,
		active: kept.active, contexts: kept.contexts,
	});
	if (!frame.ok) { return Result.err(`the workspace did not encode: ${frame.error.toString()}`); }
	const bytes: uint8[] = [];
	for (let i = 0; i < MAGIC.length; i++) { bytes.push(MAGIC.charCodeAt(i) as uint8); }
	bytes.append(versionBytes(PROTOCOL_VERSION));
	bytes.append(frame.value);
	for (const r of kept.resumes) {
		const record = encode({ kind: MessageKind.Resume, pane: r.pane, command: r.command });
		if (!record.ok) { return Result.err(`a resume command did not encode: ${record.error.toString()}`); }
		bytes.append(record.value);
	}
	return Result.ok(bytes);
}

export function keptFrom(bytes: uint8[]): Result<KeptWorkspace, string> {
	const head = MAGIC.length + 4;
	if (bytes.length < head) { return Result.err("it is shorter than its header"); }
	for (let i = 0; i < MAGIC.length; i++) {
		if (bytes[i] != (MAGIC.charCodeAt(i) as uint8)) { return Result.err("it is not a Haro workspace file"); }
	}
	const at = MAGIC.length;
	const version = ((bytes[at] as uint32) << 24) | ((bytes[at + 1] as uint32) << 16) |
		((bytes[at + 2] as uint32) << 8) | (bytes[at + 3] as uint32);
	if (version < OLDEST_PROTOCOL || version > PROTOCOL_VERSION) {
		return Result.err(`it was written at protocol ${version}, this server reads ${OLDEST_PROTOCOL} to ${PROTOCOL_VERSION}`);
	}
	const d = Decoder.create();
	d.version = version;
	const messages = d.push(bytes[head..bytes.length].slice());
	if (!messages.ok) { return Result.err(`its layout did not decode: ${messages.error.toString()}`); }
	if (messages.value.length == 0 || d.pending.length != 0) {
		return Result.err("it does not end on a whole message");
	}
	const m = messages.value[0];
	if (m.kind != MessageKind.Layout) { return Result.err("it does not start with a layout"); }
	const resumes: ResumeRecord[] = [];
	for (let i = 1; i < messages.value.length; i++) {
		const a = messages.value[i];
		if (a.kind == MessageKind.Resume) {
			resumes.push({ pane: a.pane, command: [...a.command] });
		} else if (a.kind == MessageKind.Agent) {
			const command = recordedCommand(a.agent, a.session, a.args);
			if (command !== null) { resumes.push({ pane: a.pane, command: command }); }
		} else {
			return Result.err(`it holds a ${a.kind.toString()} after its layout`);
		}
	}
	return Result.ok({ sessions: m.sessions, tabs: m.tabs, active: m.active, contexts: m.contexts, resumes: resumes });
}

export function readKeptWorkspace(path: string): Result<KeptWorkspace | null, string> {
	if (path == "" || !exists(path)) { return Result.ok(null); }
	const read = readFileBytes(path);
	if (!read.ok) { return Result.err(`${path} could not be read: ${read.error.toString()}`); }
	const bytes: uint8[] = [...read.value];
	const kept = keptFrom(bytes);
	if (!kept.ok) { return Result.err(`${path}: ${kept.error}`); }
	return Result.ok(kept.value);
}

// The socket of the holder that runs a pane's program.
export struct PaneHolder {
	pane: PaneId;
	holder: string;
}

// A file of its own, because a server of an older release refuses a workspace
// file with a record it does not know, and starts with no panes.
function holdersPath(path: string): string { return `${path}.holders`; }

export function readKeptHolders(path: string): Result<PaneHolder[], string> {
	const from = holdersPath(path);
	if (path == "" || !exists(from)) { return Result.ok([]); }
	const read = readFile(from);
	if (!read.ok) { return Result.err(`${from} could not be read: ${read.error.toString()}`); }
	const holders = JSON.parse<PaneHolder[]>(read.value);
	return holders.ok ? Result.ok(holders.value) : Result.err(`${from}: ${holders.error}`);
}

// The holders go first, so a pane in the workspace file always has its holder
// in the other.
export function writeKeptWorkspace(
	path: string,
	kept: KeptWorkspace,
	holders: PaneHolder[] = [],
): Result<void, string> {
	if (path == "") { return Result.ok(null); }
	const bytes = try keptBytes(kept);
	try replaceFile(holdersPath(path), JSON.stringify(holders).asBytes());
	return replaceFile(path, bytes);
}

export function setAside(path: string): string {
	const aside = `${path}.unread`;
	const moved = rename(path, aside);
	return moved.ok ? aside : "";
}

export function forgetKeptWorkspace(path: string): void {
	if (path == "") { return; }
	for (const kept of [path, holdersPath(path)]) {
		if (exists(kept)) { const _removed = remove(kept); }
	}
}

test "a kept workspace reads back as written, a missing file holds none, and a damaged one is refused" {
	const dir = join(tmpDir(), `haro-kept-workspace-${Date.now()}`);
	const path = join(dir, "workspace.bin");
	const none = readKeptWorkspace(path);
	assert none.ok && none.value === null;
	const made = Workspace.create(DEFAULT_DIVIDER_CELLS);
	assert made.ok;
	if (!made.ok) { return; }
	const w = made.value;
	assert w.apply({ kind: CommandKind.NewTab }, 80, 24).ok;
	assert w.apply({ kind: CommandKind.Split, pane: 1 as PaneId, axis: Axis.SideBySide, before: false }, 80, 24).ok;
	let context = PaneContext.empty(2 as PaneId);
	context.cwd = "/tmp/kept \"dir\"";
	const record: ResumeRecord = { pane: 2 as PaneId, command: ["work", "--resume", "a1-b2"] };
	assert writeKeptWorkspace(path, { sessions: w.sessions, tabs: w.tabs, active: w.active, contexts: [context], resumes: [record] },
		[{ pane: 2 as PaneId, holder: "/tmp/h.holder.1.sock" }]).ok;
	const holders = readKeptHolders(path);
	assert holders.ok && holders.value.length == 1;
	assert holders.value[0].pane == (2 as PaneId) && holders.value[0].holder == "/tmp/h.holder.1.sock";
	const back = readKeptWorkspace(path);
	assert back.ok;
	if (!back.ok) { return; }
	const kept = back.value;
	assert kept !== null;
	if (kept === null) { return; }
	assert kept.tabs.length == 1 && kept.sessions.length == 1;
	assert kept.tabs[0].root.panes().map((p: Pane): int32 => p.id as int32).join(",") == "1,2";
	assert kept.contexts.length == 1 && kept.contexts[0].cwd == "/tmp/kept \"dir\"";
	assert kept.resumes.length == 1 && kept.resumes[0].pane == (2 as PaneId) &&
		kept.resumes[0].command.join(" ") == "work --resume a1-b2";
	assert writeFileBytes(path, [104, 97, 114, 111]).ok;
	const damaged = readKeptWorkspace(path);
	assert !damaged.ok;
	const aside = setAside(path);
	assert aside != "" && exists(aside) && !exists(path);
	forgetKeptWorkspace(path);
	const forgotten = readKeptHolders(path);
	assert forgotten.ok && forgotten.value.length == 0;
	const _removed = removeAll(dir);
}

test "a workspace kept before protocol 16 resumes the agent it recorded" {
	const made = Workspace.create(DEFAULT_DIVIDER_CELLS);
	assert made.ok;
	const w = made.value;
	assert w.apply({ kind: CommandKind.NewTab }, 80, 24).ok;
	const layout = encode({
		kind: MessageKind.Layout, sessions: w.sessions, tabs: w.tabs, active: w.active, contexts: [],
	}, 15);
	const agent = encode({
		kind: MessageKind.Agent, pane: 1 as PaneId, agent: "claude", session: "a1-b2", args: "--model opus",
	}, 15);
	assert layout.ok && agent.ok;
	const head: uint8[] = [...MAGIC.asBytes(), ...versionBytes(15)];
	const kept = keptFrom([...head, ...layout.value, ...agent.value]);
	assert kept.ok, kept.ok ? "" : kept.error;
	assert kept.value.resumes.length == 1 &&
		kept.value.resumes[0].command.join(" ") == "claude --model opus --resume a1-b2";
}
