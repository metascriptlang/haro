import {
	CellRect,
	DividerCells,
	Node,
	Pane,
	PaneId,
	Placed,
	SessionId,
	TabId,
	cellRect,
	paneWith,
	panes,
	place,
} from "./tree";

export const DEFAULT_DIVIDER_CELLS: DividerCells = { cols: 1, rows: 1 };

export interface Session {
	id: SessionId;
	name: string;
	active: TabId | null;
	cols: int32;
	rows: int32;
}

export interface Tab {
	id: TabId;
	session: SessionId;
	title: string | null;
	root: Node;
	focused: PaneId;
	zoomed: PaneId | null;
}

export interface Workspace {
	sessions: Session[];
	issuedSessions: int32;
	tabs: Tab[];
	active: TabId | null;
	dividerCells: DividerCells;
	issuedPanes: int32;
	issuedTabs: int32;
	clock: int64;
}

export enum WorkspaceError {
	DividerOutOfRange,
	SizeOutOfRange,
	CellsOutOfRange,
	UnknownPane,
	UnknownTab,
	NoTabAtIndex,
	NoRoomToSplit,
	NoDivider,
	EmptyWorkspace,
	UnknownSession,
	EmptySessionName,
}

export function create(
	this typeof Workspace,
	dividerCells: DividerCells,
): Result<Workspace, WorkspaceError> {
	if (dividerCells.cols < 0 || dividerCells.rows < 0) {
		return Result.err(WorkspaceError.DividerOutOfRange);
	}
	return Result.ok({
		sessions: [],
		issuedSessions: 0,
		tabs: [],
		active: null,
		dividerCells: dividerCells,
		issuedPanes: 0,
		issuedTabs: 0,
		clock: 0,
	});
}

export function restored(
	this typeof Workspace,
	dividerCells: DividerCells,
	sessions: Session[],
	tabs: Tab[],
	active: TabId | null,
): Result<Workspace, WorkspaceError> {
	const w = try Workspace.create(dividerCells);
	if (tabs.length == 0) { return Result.err(WorkspaceError.EmptyWorkspace); }
	const seen: int32[] = [];
	for (const t of tabs) {
		if (!sessions.some((x: Session): boolean => x.id == t.session)) {
			return Result.err(WorkspaceError.UnknownSession);
		}
		for (const p of t.root.panes()) {
			const id = p.id as int32;
			if (seen.includes(id)) { return Result.err(WorkspaceError.UnknownPane); }
			seen.push(id);
			w.issuedPanes = Math.max(w.issuedPanes, id);
			if (p.focusedAt > w.clock) { w.clock = p.focusedAt; }
		}
		w.issuedTabs = Math.max(w.issuedTabs, t.id as int32);
	}
	for (const x of sessions) {
		w.issuedSessions = Math.max(w.issuedSessions, x.id as int32);
	}
	if (active !== null && !tabs.some((t: Tab): boolean => t.id == active)) {
		return Result.err(WorkspaceError.UnknownTab);
	}
	w.sessions = sessions;
	w.tabs = tabs;
	w.active = active ?? tabs[0].id;
	return Result.ok(w);
}

export function layout(
	this tab: Tab,
	cols: int32,
	rows: int32,
	dividerCells: DividerCells,
): Placed[] {
	const whole = cellRect(0, 0, cols, rows);
	const placed = tab.root.place(whole, dividerCells);
	const zoomed = tab.zoomed;
	if (zoomed === null) { return placed; }
	return placed.map(
		(p: Placed): Placed =>
			p.pane.id == zoomed ? { pane: p.pane, rect: whole } : p,
	);
}

export function sessionWith(this w: Workspace, id: SessionId): Session | null {
	for (const session of w.sessions) {
		if (session.id == id) { return session; }
	}
	return null;
}

export function sessionOf(this w: Workspace, tab: Tab): Session {
	const session = w.sessionWith(tab.session);
	if (session === null) { throw new Error("tab has no session"); }
	return session;
}

export function sessionTabs(this w: Workspace, id: SessionId): Tab[] {
	return w.tabs.filter((tab: Tab): boolean => tab.session == id);
}

export function activeSession(this w: Workspace): Session | null {
	const tab = w.activeTab();
	return tab === null ? null : w.sessionWith(tab.session);
}

export function activeTab(this w: Workspace): Tab | null {
	const active = w.active;
	if (active === null) { return null; }
	return w.tabWith(active);
}

export function focusedPane(this w: Workspace): PaneId | null {
	return w.activeTab()?.focused ?? null;
}

export function tabWith(this w: Workspace, id: TabId): Tab | null {
	for (const tab of w.tabs) {
		if (tab.id == id) { return tab; }
	}
	return null;
}

export function tabOf(this w: Workspace, id: PaneId): Tab | null {
	for (const tab of w.tabs) {
		if (tab.root.paneWith(id) !== null) { return tab; }
	}
	return null;
}

export function currentTab(this w: Workspace): Result<Tab, WorkspaceError> {
	const tab = w.activeTab();
	if (tab === null) { return Result.err(WorkspaceError.EmptyWorkspace); }
	return Result.ok(tab);
}

export function sessionRect(session: Session): CellRect {
	return cellRect(0, 0, session.cols, session.rows);
}

export function issuePane(this w: Workspace, origin: PaneId | null): Pane {
	w.issuedPanes += 1;
	return {
		id: w.issuedPanes as PaneId,
		origin: origin,
		focusedAt: 0,
		rect: cellRect(0, 0, 0, 0),
	};
}

export function touch(this w: Workspace, pane: Pane): void {
	w.clock += 1;
	pane.focusedAt = w.clock;
}

export function focusIn(this w: Workspace, tab: Tab, id: PaneId): void {
	const pane = tab.root.paneWith(id);
	if (pane === null) { return; }
	tab.focused = id;
	w.touch(pane);
}

export function wrapped(index: int32, count: int32): int32 {
	return ((index % count) + count) % count;
}
