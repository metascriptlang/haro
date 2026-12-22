import {
	MAX_PROGRAM_REPORTS,
	ProgramNeed,
	ProgramReport,
	ProgramState,
} from "../../vt/programStatus";
import { FOREGROUND_WORDS, PaneContext } from "../../workspace/paneContext";
import { Pane, PaneId, TabId, panes } from "../../workspace/tree";
import { Session, Tab } from "../../workspace/workspace";
import { Message, MessageKind, ProtocolError } from "./message";
import { node, session } from "./readWorkspace";
import {
	Reader,
	count,
	flag,
	i32,
	optionalPane,
	optionalTab,
	optionalText,
	pane,
	tab,
	text,
	texts,
	u64,
} from "./reader";
import { countsSeenTurns, recordsAgents, tracksUpstream } from "./version";

function sessions(this r: Reader): Result<Session[], ProtocolError> {
	const total = try r.count();
	const out: Session[] = [];
	for (let i: int32 = 0; i < total; i++) {
		const id = try r.session();
		const name = try r.text();
		const active = try r.optionalTab();
		const cols = try r.i32();
		const rows = try r.i32();
		if ((name != "" && name.trim() == "") || cols < 1 || rows < 1 ||
			out.some((s: Session): boolean => s.id == id)) {
			return Result.err(ProtocolError.InvalidSession);
		}
		out.push({ id: id, name: name, active: active, cols: cols, rows: rows });
	}
	return Result.ok(out);
}

function tabs(
	this r: Reader,
	owners: Session[],
): Result<Tab[], ProtocolError> {
	const total = try r.count();
	const out: Tab[] = [];
	for (let i: int32 = 0; i < total; i++) {
		const id = try r.tab();
		const owner = try r.session();
		const title = try r.optionalText();
		const root = try r.node(1);
		const focused = try r.pane();
		const zoomed = try r.optionalPane();
		if (!owners.some((s: Session): boolean => s.id == owner) ||
			out.some((t: Tab): boolean => t.id == id)) {
			return Result.err(ProtocolError.InvalidSession);
		}
		out.push({
			id: id,
			session: owner,
			title: title,
			root: root,
			focused: focused,
			zoomed: zoomed,
		});
	}
	return Result.ok(out);
}

function showsOwnTab(s: Session, all: Tab[]): boolean {
	const active = s.active;
	return active !== null &&
		all.some((t: Tab): boolean => t.session == s.id && t.id == active);
}

function holdsTab(all: Tab[], id: TabId): boolean {
	return all.some((t: Tab): boolean => t.id == id);
}

function holdsPane(all: Tab[], id: PaneId): boolean {
	return all.some((t: Tab): boolean =>
		t.root.panes().some((p: Pane): boolean => p.id == id)
	);
}

function within(low: int32, value: int32, high: int32): boolean {
	return value >= low && value <= high;
}

// Only a blocked program names a need, and only a working or a blocked one
// reports progress.
function reportHolds(state: int32, need: int32, progress: int32): boolean {
	const blocked = state == (ProgramState.Blocked as int32);
	const working = state == (ProgramState.Working as int32);
	return within(0, state, ProgramState.Error as int32) &&
		within(0, need, ProgramNeed.Auth as int32) &&
		within(-1, progress, 100) &&
		(blocked || need == 0) &&
		(working || blocked || progress == -1);
}

function program(this r: Reader): Result<ProgramReport, ProtocolError> {
	const id = try r.text();
	const state = try r.i32();
	const need = try r.i32();
	const progress = try r.i32();
	const app = try r.text();
	const title = try r.text();
	const message = try r.text();
	if (!reportHolds(state, need, progress)) {
		return Result.err(ProtocolError.InvalidContext);
	}
	return Result.ok({
		id: id,
		state: state as ProgramState,
		need: need as ProgramNeed,
		progress: progress,
		app: app,
		title: title,
		message: message,
	});
}

function programs(this r: Reader): Result<ProgramReport[], ProtocolError> {
	const total = try r.count();
	if (total > MAX_PROGRAM_REPORTS) {
		return Result.err(ProtocolError.InvalidContext);
	}
	const out: ProgramReport[] = [];
	for (let i: int32 = 0; i < total; i++) {
		const report = try r.program();
		if (out.some((p: ProgramReport): boolean => p.id == report.id)) {
			return Result.err(ProtocolError.InvalidContext);
		}
		out.push(report);
	}
	return Result.ok(out);
}

function context(this r: Reader): Result<PaneContext, ProtocolError> {
	const id = try r.pane();
	const cwd = try r.text();
	const root = try r.text();
	const folder = try r.text();
	const repo = try r.text();
	const branch = try r.text();
	const error = try r.text();
	const reports = try r.programs();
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
	if (ahead < 0 || behind < 0) {
		return Result.err(ProtocolError.InvalidContext);
	}
	return Result.ok({
		pane: id,
		cwd: cwd,
		root: root,
		folder: folder,
		repo: repo,
		branch: branch,
		upstream: upstream,
		ahead: ahead,
		behind: behind,
		syncing: syncing,
		error: error,
		programs: reports,
		turns: turns,
		seen: seen,
		foreground: foreground,
		resumes: resumes,
	});
}

function contexts(
	this r: Reader,
	all: Tab[],
): Result<PaneContext[], ProtocolError> {
	const total = try r.count();
	const out: PaneContext[] = [];
	for (let i: int32 = 0; i < total; i++) {
		const read = try r.context();
		if (out.some((c: PaneContext): boolean => c.pane == read.pane) ||
			!holdsPane(all, read.pane)) {
			return Result.err(ProtocolError.InvalidContext);
		}
		out.push(read);
	}
	return Result.ok(out);
}

export function layout(this r: Reader): Result<Message, ProtocolError> {
	const allSessions = try r.sessions();
	const allTabs = try r.tabs(allSessions);
	if (!allSessions.every((s: Session): boolean => showsOwnTab(s, allTabs))) {
		return Result.err(ProtocolError.InvalidSession);
	}
	const active = try r.optionalTab();
	if (active !== null && !holdsTab(allTabs, active)) {
		return Result.err(ProtocolError.InvalidSession);
	}
	const contexts = try r.contexts(allTabs);
	return Result.ok({
		kind: MessageKind.Layout,
		sessions: allSessions,
		tabs: allTabs,
		active: active,
		contexts: contexts,
	});
}
