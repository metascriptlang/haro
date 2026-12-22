import { Session, Workspace, focusedPane, layout, sessionOf } from "./model";
import { CellRect, PaneId, TabId, panes } from "./tree";

export struct TabEntry {
	id: TabId;
	title: string | null;
}

export enum EventKind {
	PaneClosed,
	TabsChanged,
	PaneOpened,
	PaneResized,
	ZoomChanged,
	FocusChanged,
	WorkspaceEmpty,
}

export struct WorkspaceEvent = match (kind: EventKind) {
	EventKind.PaneClosed => { pane: PaneId },
	EventKind.TabsChanged => { tabs: TabEntry[], active: TabId | null },
	EventKind.PaneOpened => {
		pane: PaneId,
		tab: TabId,
		origin: PaneId | null,
		rect: CellRect,
	},
	EventKind.PaneResized => { pane: PaneId, rect: CellRect },
	EventKind.ZoomChanged => { tab: TabId, pane: PaneId | null },
	EventKind.FocusChanged => { pane: PaneId },
	EventKind.WorkspaceEmpty => {},
};

struct ZoomEntry {
	tab: TabId;
	pane: PaneId | null;
}

export struct Snapshot {
	sessions: Session[];
	panes: PaneId[];
	tabs: TabEntry[];
	active: TabId | null;
	zooms: ZoomEntry[];
	focused: PaneId | null;
}

export function snapshot(this w: Workspace): Snapshot {
	const ids: PaneId[] = [];
	const entries: TabEntry[] = [];
	const zooms: ZoomEntry[] = [];
	for (const tab of w.tabs) {
		for (const pane of tab.root.panes()) { ids.push(pane.id); }
		entries.push({ id: tab.id, title: tab.title });
		zooms.push({ tab: tab.id, pane: tab.zoomed });
	}
	return {
		sessions: w.sessions.map((s: Session): Session => ({ ...s })),
		panes: ids,
		tabs: entries,
		active: w.active,
		zooms: zooms,
		focused: w.focusedPane(),
	};
}

function samePane(a: PaneId | null, b: PaneId | null): boolean {
	if (a === null || b === null) { return a === null && b === null; }
	return a == b;
}

function sameTab(a: TabId | null, b: TabId | null): boolean {
	if (a === null || b === null) { return a === null && b === null; }
	return a == b;
}

function sameSessions(a: Session[], b: Session[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < a.length; i++) {
		if (!(a[i].id == b[i].id) || a[i].name != b[i].name) { return false; }
		if (!sameTab(a[i].active, b[i].active)) { return false; }
	}
	return true;
}

function sameEntries(a: TabEntry[], b: TabEntry[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < a.length; i++) {
		if (!(a[i].id == b[i].id) || a[i].title != b[i].title) { return false; }
	}
	return true;
}

function sameTabs(a: Snapshot, b: Snapshot): boolean {
	return (
		sameSessions(a.sessions, b.sessions) &&
		sameTab(a.active, b.active) &&
		sameEntries(a.tabs, b.tabs)
	);
}

function zoomBefore(before: Snapshot, tab: TabId): PaneId | null {
	for (const z of before.zooms) {
		if (z.tab == tab) { return z.pane; }
	}
	return null;
}

function placePanes(this w: Workspace, before: Snapshot): WorkspaceEvent[] {
	const opened: WorkspaceEvent[] = [];
	const resized: WorkspaceEvent[] = [];
	for (const tab of w.tabs) {
		const session = w.sessionOf(tab);
		const laid = tab.layout(session.cols, session.rows, w.dividerCells);
		for (const p of laid) {
			if (!before.panes.includes(p.pane.id)) {
				opened.push({
					kind: EventKind.PaneOpened,
					pane: p.pane.id,
					tab: tab.id,
					origin: p.pane.origin,
					rect: p.rect,
				});
			} else if (!(p.pane.rect == p.rect)) {
				resized.push({
					kind: EventKind.PaneResized,
					pane: p.pane.id,
					rect: p.rect,
				});
			}
			p.pane.rect = p.rect;
		}
	}
	return [...opened, ...resized];
}

export function changesSince(
	this w: Workspace,
	before: Snapshot,
): WorkspaceEvent[] {
	const after = w.snapshot();
	const events: WorkspaceEvent[] = [];
	for (const id of before.panes) {
		if (!after.panes.includes(id)) {
			events.push({ kind: EventKind.PaneClosed, pane: id });
		}
	}
	if (!sameTabs(before, after)) {
		events.push({
			kind: EventKind.TabsChanged,
			tabs: after.tabs,
			active: after.active,
		});
	}
	for (const e of w.placePanes(before)) { events.push(e); }
	for (const z of after.zooms) {
		if (!samePane(zoomBefore(before, z.tab), z.pane)) {
			events.push({
				kind: EventKind.ZoomChanged,
				tab: z.tab,
				pane: z.pane,
			});
		}
	}
	const focused = after.focused;
	if (focused !== null && !samePane(before.focused, focused)) {
		events.push({ kind: EventKind.FocusChanged, pane: focused });
	}
	if (before.tabs.length > 0 && after.tabs.length == 0) {
		events.push({ kind: EventKind.WorkspaceEmpty });
	}
	return events;
}
