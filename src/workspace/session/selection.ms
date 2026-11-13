import { SessionId } from "../tree";
import {
	Session, Tab, Workspace, WorkspaceCommand, WorkspaceError, WorkspaceEvent,
	activeSession, apply, sessionWith, tabWith,
} from "../workspace";

export interface SessionSelection {
	session: SessionId | null;
}

export function selectedSession(this selection: SessionSelection, w: Workspace): Session | null {
	const id = selection.session;
	const existing = id === null ? null : w.sessionWith(id);
	if (existing !== null) { return existing; }
	const first = w.sessions.length == 0 ? null : w.sessions[0];
	selection.session = first?.id ?? null;
	return first;
}

export function selectedTab(this selection: SessionSelection, w: Workspace): Tab | null {
	const session = selection.selectedSession(w);
	const id = session?.active ?? null;
	return id === null ? null : w.tabWith(id);
}

export function applySelected(
	this selection: SessionSelection,
	w: Workspace,
	command: WorkspaceCommand,
	cols: int32,
	rows: int32,
): Result<WorkspaceEvent[], WorkspaceError> {
	w.active = selection.selectedTab(w)?.id ?? null;
	const applied = w.apply(command, cols, rows);
	if (applied.ok) { selection.session = w.activeSession()?.id ?? null; }
	return applied;
}
