import { ensureDir, exists, readFileBytes, remove, removeAll, rename, writeFileBytes } from "std/fs";
import { dirname, join } from "std/fs/path";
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
import { stateDir } from "./cli";
import { append } from "../pty/bytes";

const MAGIC = "haro-workspace\n";

export struct KeptWorkspace {
	sessions: Session[];
	tabs: Tab[];
	active: TabId | null;
	contexts: PaneContext[];
}

export function keptWorkspacePath(socket: string): string {
	const name = socket.split("/").pop() ?? "";
	return `${stateDir()}/workspace-${name.replaceAll(".", "-")}.bin`;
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
	if (messages.value.length != 1 || d.pending.length != 0) {
		return Result.err("it does not hold exactly one whole layout");
	}
	const m = messages.value[0];
	if (m.kind != MessageKind.Layout) { return Result.err("it does not hold a layout"); }
	return Result.ok({ sessions: m.sessions, tabs: m.tabs, active: m.active, contexts: m.contexts });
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

export function writeKeptWorkspace(path: string, kept: KeptWorkspace): Result<void, string> {
	if (path == "") { return Result.ok(null); }
	const bytes = try keptBytes(kept);
	const made = ensureDir(dirname(path));
	if (!made.ok) { return Result.err(`${dirname(path)} could not be made: ${made.error.toString()}`); }
	const fresh = `${path}.new`;
	const wrote = writeFileBytes(fresh, bytes);
	if (!wrote.ok) { return Result.err(`${fresh} could not be written: ${wrote.error.toString()}`); }
	const moved = rename(fresh, path);
	if (!moved.ok) { return Result.err(`${path} could not be replaced: ${moved.error.toString()}`); }
	return Result.ok(null);
}

export function setAside(path: string): string {
	const aside = `${path}.unread`;
	const moved = rename(path, aside);
	return moved.ok ? aside : "";
}

export function forgetKeptWorkspace(path: string): void {
	if (path != "" && exists(path)) { const _removed = remove(path); }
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
	assert writeKeptWorkspace(path, { sessions: w.sessions, tabs: w.tabs, active: w.active, contexts: [context] }).ok;
	const back = readKeptWorkspace(path);
	assert back.ok;
	if (!back.ok) { return; }
	const kept = back.value;
	assert kept !== null;
	if (kept === null) { return; }
	assert kept.tabs.length == 1 && kept.sessions.length == 1;
	assert kept.tabs[0].root.panes().map((p: Pane): int32 => p.id as int32).join(",") == "1,2";
	assert kept.contexts.length == 1 && kept.contexts[0].cwd == "/tmp/kept \"dir\"";
	assert writeFileBytes(path, [104, 97, 114, 111]).ok;
	const damaged = readKeptWorkspace(path);
	assert !damaged.ok;
	const aside = setAside(path);
	assert aside != "" && exists(aside) && !exists(path);
	forgetKeptWorkspace(path);
	const _removed = removeAll(dir);
}
