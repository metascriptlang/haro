import {
	Session,
	Tab,
	Workspace,
	WorkspaceError,
	activeSession,
	currentTab,
	issuePane,
	sessionOf,
	sessionTabs,
	sessionWith,
	tabWith,
	touch,
	wrapped,
} from "./model";
import { CellRect, SessionId, TabId, leaf } from "./tree";

function indexOf(tabs: Tab[], id: TabId): int32 {
	return tabs.findIndex((tab: Tab): boolean => tab.id == id) as int32;
}

function openTab(this w: Workspace, session: Session): void {
	w.issuedTabs += 1;
	const pane = w.issuePane(null);
	const tab: Tab = {
		id: w.issuedTabs as TabId,
		session: session.id,
		title: null,
		root: leaf(pane),
		focused: pane.id,
		zoomed: null,
	};
	w.tabs.push(tab);
	w.active = tab.id;
	session.active = tab.id;
	w.touch(pane);
}

function openSession(this w: Workspace, name: string, size: CellRect): void {
	w.issuedSessions += 1;
	const session: Session = {
		id: w.issuedSessions as SessionId,
		name: name,
		active: null,
		cols: size.cols,
		rows: size.rows,
	};
	w.sessions.push(session);
	w.openTab(session);
}

export function newSession(
	this w: Workspace,
	name: string | null,
	size: CellRect,
): Result<void, WorkspaceError> {
	const trimmed = name === null ? "" : name.trim();
	if (name !== null && trimmed == "") {
		return Result.err(WorkspaceError.EmptySessionName);
	}
	w.openSession(trimmed, size);
	return Result.ok(null);
}

export function selectSession(
	this w: Workspace,
	id: SessionId,
): Result<void, WorkspaceError> {
	const session = w.sessionWith(id);
	if (session === null) { return Result.err(WorkspaceError.UnknownSession); }
	w.active = session.active;
	return Result.ok(null);
}

export function renameSession(
	this w: Workspace,
	id: SessionId,
	name: string,
): Result<void, WorkspaceError> {
	const session = w.sessionWith(id);
	if (session === null) { return Result.err(WorkspaceError.UnknownSession); }
	const trimmed = name.trim();
	if (trimmed == "") { return Result.err(WorkspaceError.EmptySessionName); }
	session.name = trimmed;
	return Result.ok(null);
}

export function newTab(this w: Workspace, size: CellRect): void {
	const session = w.activeSession();
	if (session === null) {
		w.openSession("", size);
	} else {
		w.openTab(session);
	}
}

export function closeTab(
	this w: Workspace,
	id: TabId,
): Result<void, WorkspaceError> {
	const index = indexOf(w.tabs, id);
	if (index < 0) { return Result.err(WorkspaceError.UnknownTab); }
	const closing = w.tabs[index];
	const session = w.sessionOf(closing);
	const at = indexOf(w.sessionTabs(session.id), id);
	w.tabs = w.tabs.filter((tab: Tab): boolean => !(tab.id == id));
	const remaining = w.sessionTabs(session.id);
	if (remaining.length == 0) {
		w.sessions = w.sessions.filter(
			(s: Session): boolean => !(s.id == session.id),
		);
	} else if (session.active !== null && session.active == id) {
		session.active = remaining[Math.min(at, remaining.length - 1)].id;
	}
	const active = w.active;
	if (active === null || !(active == id)) { return Result.ok(null); }
	if (remaining.length > 0) {
		w.active = session.active;
	} else if (w.tabs.length == 0) {
		w.active = null;
	} else {
		w.active = w.tabs[Math.min(index, w.tabs.length - 1)].id;
	}
	return Result.ok(null);
}

export function renameTab(
	this w: Workspace,
	id: TabId,
	title: string | null,
): Result<void, WorkspaceError> {
	const tab = w.tabWith(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownTab); }
	tab.title = title;
	return Result.ok(null);
}

export function selectTab(
	this w: Workspace,
	id: TabId,
): Result<void, WorkspaceError> {
	const tab = w.tabWith(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownTab); }
	w.active = tab.id;
	return Result.ok(null);
}

export function gotoTab(
	this w: Workspace,
	index: int32,
): Result<void, WorkspaceError> {
	const session = w.activeSession();
	const tabs = session === null ? [] : w.sessionTabs(session.id);
	if (index < 0 || index >= tabs.length) {
		return Result.err(WorkspaceError.NoTabAtIndex);
	}
	w.active = tabs[index].id;
	return Result.ok(null);
}

export function cycleTab(
	this w: Workspace,
	by: int32,
): Result<void, WorkspaceError> {
	const tab = try w.currentTab();
	const tabs = w.sessionTabs(tab.session);
	const at = indexOf(tabs, tab.id);
	w.active = tabs[wrapped(at + by, tabs.length)].id;
	return Result.ok(null);
}

export function moveTab(
	this w: Workspace,
	by: int32,
): Result<void, WorkspaceError> {
	const active = try w.currentTab();
	const siblings = w.sessionTabs(active.session);
	const to = wrapped(indexOf(siblings, active.id) + by, siblings.length);
	const order = siblings.filter((tab: Tab): boolean => !(tab.id == active.id));
	order.splice(to, 0, active);
	let at: int32 = 0;
	w.tabs = w.tabs.map((tab: Tab): Tab => {
		if (!(tab.session == active.session)) { return tab; }
		const moved = order[at];
		at += 1;
		return moved;
	});
	return Result.ok(null);
}
