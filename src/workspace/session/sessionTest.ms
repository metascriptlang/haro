import { Axis, PaneId, SessionId, TabId } from "../tree";
import {
	CommandKind, Session, Tab, Workspace, WorkspaceCommand, activeSession,
	activeTab, apply, create, sessionTabs, sessionWith,
} from "../workspace";
import { panes } from "../tree";
import { SessionSelection, applySelected, selectedTab } from "./selection";

function workspace(): Workspace {
	const made = Workspace.create({ cols: 1, rows: 1 });
	if (!made.ok) { throw new Error("workspace refused"); }
	return made.value;
}

function run(w: Workspace, command: WorkspaceCommand): void {
	const got = w.apply(command, 100, 40);
	if (!got.ok) { throw new Error(got.error.toString()); }
}

function active(w: Workspace): Tab {
	const tab = w.activeTab();
	if (tab === null) { throw new Error("no active tab"); }
	return tab;
}

function session(w: Workspace): Session {
	const selected = w.activeSession();
	if (selected === null) { throw new Error("no active session"); }
	return selected;
}

function view(selection: SessionSelection, w: Workspace): Tab {
	const tab = selection.selectedTab(w);
	if (tab === null) { throw new Error("no selected tab"); }
	return tab;
}

function runSelected(
	selection: SessionSelection,
	w: Workspace,
	command: WorkspaceCommand,
	cols: int32 = 100,
	rows: int32 = 40,
): void {
	const got = selection.applySelected(w, command, cols, rows);
	if (!got.ok) { throw new Error(got.error.toString()); }
}

test "the first tab belongs to a real default session" {
	const w = workspace();
	assert w.sessions.length == 0;
	run(w, { kind: CommandKind.NewTab });
	assert w.sessions.length == 1;
	assert session(w).name == "";
	assert active(w).session == w.sessions[0].id;
}

test "sessions own separate tab lists and preserve their active tab" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewSession, name: "Build" });
	assert w.sessions.length == 2;
	assert w.sessionTabs(1 as SessionId).length == 2;
	assert w.sessionTabs(2 as SessionId).length == 1;
	assert session(w).name == "Build";
	run(w, { kind: CommandKind.SelectSession, session: 1 as SessionId });
	assert active(w).id == 2 as TabId;
	run(w, { kind: CommandKind.SelectSession, session: 2 as SessionId });
	assert active(w).id == 3 as TabId;
}

test "tab shortcuts and cycling stay inside the selected session" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewSession, name: "Two" });
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.GotoTab, index: 0 });
	assert active(w).id == 2 as TabId;
	run(w, { kind: CommandKind.CycleTab, by: -1 });
	assert active(w).id == 3 as TabId;
	assert !w.apply({ kind: CommandKind.GotoTab, index: 2 }, 100, 40).ok;
	assert active(w).id == 3 as TabId;
}

test "tab moves do not move a tab into another session" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewSession, name: "Two" });
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.MoveTab, by: -1 });
	const tabs = w.sessionTabs(2 as SessionId);
	assert tabs[0].id == 3 as TabId;
	assert tabs[1].id == 2 as TabId;
	assert w.sessionTabs(1 as SessionId)[0].id == 1 as TabId;
}

test "closing a tab prefers its session and retires only an empty session" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewSession, name: "Two" });
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.CloseTab, tab: 3 as TabId });
	assert active(w).id == 2 as TabId;
	run(w, { kind: CommandKind.CloseTab, tab: 2 as TabId });
	assert w.sessionWith(2 as SessionId) === null;
	assert w.sessions.length == 1;
	assert active(w).id == 1 as TabId;
	run(w, { kind: CommandKind.NewSession, name: null });
	assert session(w).id == 3 as SessionId;
}

test "pane identifiers remain machine-wide across sessions" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewSession, name: "Two" });
	run(w, { kind: CommandKind.Split, pane: 2 as PaneId,
		axis: Axis.SideBySide, before: false });
	assert w.issuedPanes == 3;
	run(w, { kind: CommandKind.FocusPane, pane: 1 as PaneId });
	assert session(w).id == 1 as SessionId;
	assert active(w).focused == 1 as PaneId;
}

test "unknown sessions and empty names fail without changing state" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	assert !w.apply({ kind: CommandKind.SelectSession,
		session: 99 as SessionId }, 100, 40).ok;
	assert !w.apply({ kind: CommandKind.NewSession, name: "  " }, 100, 40).ok;
	assert !w.apply({ kind: CommandKind.RenameSession,
		session: 1 as SessionId, name: "" }, 100, 40).ok;
	assert w.sessions.length == 1 && active(w).id == 1 as TabId;
	run(w, { kind: CommandKind.RenameSession,
		session: 1 as SessionId, name: " Work " });
	assert session(w).name == "Work";
}

test "two clients select and create tabs in independent sessions" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	const a: SessionSelection = { session: 1 as SessionId };
	const b: SessionSelection = { session: 1 as SessionId };
	runSelected(a, w, { kind: CommandKind.NewSession, name: "Build" });
	runSelected(b, w, { kind: CommandKind.NewTab });
	assert view(a, w).id == 2 as TabId;
	assert view(a, w).session == 2 as SessionId;
	assert view(b, w).id == 3 as TabId;
	assert view(b, w).session == 1 as SessionId;
}

test "fitting one client's session does not resize another session" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	const a: SessionSelection = { session: 1 as SessionId };
	const b: SessionSelection = { session: 1 as SessionId };
	runSelected(b, w, { kind: CommandKind.NewSession, name: "Build" });
	runSelected(a, w, { kind: CommandKind.Fit }, 80, 24);
	runSelected(b, w, { kind: CommandKind.Fit }, 121, 51);
	const first = view(a, w).root.panes()[0].rect;
	const second = view(b, w).root.panes()[0].rect;
	assert first.cols == 80 && first.rows == 24;
	assert second.cols == 121 && second.rows == 51;
}

test "a refused session command preserves both client selections" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	const a: SessionSelection = { session: 1 as SessionId };
	const b: SessionSelection = { session: 1 as SessionId };
	runSelected(b, w, { kind: CommandKind.NewSession, name: "Build" });
	const got = a.applySelected(w, { kind: CommandKind.SelectSession,
		session: 99 as SessionId }, 100, 40);
	assert !got.ok;
	assert view(a, w).id == 1 as TabId;
	assert view(b, w).id == 2 as TabId;
	assert w.sessions.length == 2;
}

test "selecting a tab by id selects its session without a global index" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	run(w, { kind: CommandKind.NewSession, name: "Two" });
	run(w, { kind: CommandKind.NewTab });
	const a: SessionSelection = { session: 1 as SessionId };
	runSelected(a, w, { kind: CommandKind.SelectTab, tab: 3 as TabId });
	assert view(a, w).id == 3 as TabId;
	assert view(a, w).session == 2 as SessionId;
	assert !a.applySelected(w, { kind: CommandKind.SelectTab,
		tab: 99 as TabId }, 100, 40).ok;
	assert view(a, w).id == 3 as TabId;
}

test "retiring a session moves its viewers without disturbing other viewers" {
	const w = workspace();
	run(w, { kind: CommandKind.NewTab });
	const a: SessionSelection = { session: 1 as SessionId };
	const b: SessionSelection = { session: 1 as SessionId };
	runSelected(a, w, { kind: CommandKind.NewSession, name: "Two" });
	runSelected(b, w, { kind: CommandKind.NewSession, name: "Three" });
	const observer: SessionSelection = { session: 2 as SessionId };
	runSelected(b, w, { kind: CommandKind.CloseTab, tab: 2 as TabId });
	assert view(a, w).session == 1 as SessionId;
	assert view(observer, w).session == 1 as SessionId;
	assert view(b, w).session == 3 as SessionId;
	assert w.sessions.length == 2;
}
