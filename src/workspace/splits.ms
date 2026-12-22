import {
	Tab,
	Workspace,
	WorkspaceError,
	activeTab,
	currentTab,
	focusIn,
	issuePane,
	sessionOf,
	sessionRect,
	tabOf,
	wrapped,
} from "./model";
import { Direction, axisOf, nearest, rectOf, toward } from "./neighbours";
import { closeTab } from "./tabs";
import {
	Axis,
	CellRect,
	Frame,
	MIN_PANE_CELLS,
	NodeKind,
	Pane,
	PaneId,
	along,
	ancestors,
	cellRect,
	firstCells,
	paneWith,
	panes,
	place,
	resizeLimits,
	setFirstCells,
	swapLeaves,
	withSplit,
	without,
} from "./tree";

export function split(
	this w: Workspace,
	id: PaneId,
	axis: Axis,
	before: boolean,
	whole: CellRect,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	const divider = w.dividerCells;
	const rect = rectOf(tab.root.place(whole, divider), id);
	const needed = 2 * MIN_PANE_CELLS + divider.along(axis);
	if (rect !== null && rect.along(axis) < needed) {
		return Result.err(WorkspaceError.NoRoomToSplit);
	}
	const created = w.issuePane(id);
	tab.root = tab.root.withSplit(id, created, axis, before);
	tab.zoomed = null;
	w.focusIn(tab, created.id);
	return Result.ok(null);
}

export function closePane(
	this w: Workspace,
	id: PaneId,
	whole: CellRect,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	const closed = tab.root.paneWith(id);
	const old = tab.root.place(whole, w.dividerCells);
	const rest = tab.root.without(id);
	if (closed === null || rest === null) { return w.closeTab(tab.id); }
	tab.root = rest;
	tab.zoomed = null;
	if (!(tab.focused == id)) { return Result.ok(null); }
	const origin = closed.origin;
	if (origin !== null && rest.paneWith(origin) !== null) {
		w.focusIn(tab, origin);
		return Result.ok(null);
	}
	const next = nearest(
		rest.place(whole, w.dividerCells),
		rectOf(old, id) ?? whole,
	);
	w.focusIn(tab, next.id);
	return Result.ok(null);
}

export function swapPanes(
	this w: Workspace,
	pane: PaneId,
	active: PaneId,
): Result<void, WorkspaceError> {
	const tab = w.activeTab();
	if (tab === null || tab.focused != active) {
		return Result.err(WorkspaceError.UnknownPane);
	}
	const a = tab.root.paneWith(active);
	const b = tab.root.paneWith(pane);
	if (a === null || b === null) {
		return Result.err(WorkspaceError.UnknownPane);
	}
	tab.root = tab.root.swapLeaves(a, b);
	return Result.ok(null);
}

export function focusPane(
	this w: Workspace,
	id: PaneId,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	w.active = tab.id;
	if (tab.focused == id) { return Result.ok(null); }
	const zoomed = tab.zoomed;
	if (zoomed !== null && !(zoomed == id)) { tab.zoomed = null; }
	w.focusIn(tab, id);
	return Result.ok(null);
}

function focusToward(
	this w: Workspace,
	tab: Tab,
	from: PaneId,
	d: Direction,
	whole: CellRect,
): void {
	if (tab.zoomed !== null) { return; }
	const placed = tab.root.place(whole, w.dividerCells);
	const target = toward(placed, from, d, w.dividerCells);
	if (target !== null) { w.focusIn(tab, target.id); }
}

export function focusDirection(
	this w: Workspace,
	d: Direction,
	from: PaneId | null,
	whole: CellRect,
): Result<void, WorkspaceError> {
	if (from === null) {
		const current = try w.currentTab();
		w.focusToward(current, current.focused, d, whole);
		return Result.ok(null);
	}
	const tab = w.tabOf(from);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	const session = w.sessionOf(tab);
	w.active = tab.id;
	w.focusToward(tab, from, d, sessionRect(session));
	return Result.ok(null);
}

export function openSides(
	this w: Workspace,
	tab: Tab,
	pane: PaneId,
	cols: int32,
	rows: int32,
): BitSet<Direction> {
	let open = 0 as BitSet<Direction>;
	if (tab.zoomed !== null) { return open; }
	const placed = tab.root.place(cellRect(0, 0, cols, rows), w.dividerCells);
	for (const d of [
		Direction.Left,
		Direction.Right,
		Direction.Up,
		Direction.Down,
	]) {
		if (toward(placed, pane, d, w.dividerCells) !== null) {
			open = open.incl(d);
		}
	}
	return open;
}

export function cyclePane(
	this w: Workspace,
	by: int32,
): Result<void, WorkspaceError> {
	const tab = try w.currentTab();
	const order = tab.root.panes();
	if (order.length < 2 || tab.zoomed !== null) { return Result.ok(null); }
	const at = order.findIndex(
		(p: Pane): boolean => p.id == tab.focused,
	) as int32;
	const next = order[wrapped(at + by, order.length)];
	if (!(next.id == tab.focused)) { w.focusIn(tab, next.id); }
	return Result.ok(null);
}

function shift(this w: Workspace, tab: Tab, frame: Frame, by: int32): void {
	const divider = w.dividerCells.along(frame.split.axis);
	const size = frame.rect.along(frame.split.axis);
	const [low, high] = frame.split.resizeLimits(size, divider);
	if (low > high) { return; }
	const current = frame.split.firstCells(size, divider);
	const moved = Math.min(Math.max(current + by, low), high);
	tab.zoomed = null;
	frame.split.setFirstCells(moved, size, divider);
}

export function resize(
	this w: Workspace,
	d: Direction,
	cells: int32,
	whole: CellRect,
): Result<void, WorkspaceError> {
	const tab = try w.currentTab();
	if (cells < 1) { return Result.err(WorkspaceError.CellsOutOfRange); }
	const axis = axisOf(d);
	const frames = tab.root.ancestors(tab.focused, whole, w.dividerCells) ?? [];
	for (const frame of frames) {
		if (frame.split.axis != axis) { continue; }
		const back = d == Direction.Left || d == Direction.Up;
		w.shift(tab, frame, back ? -cells : cells);
		break;
	}
	return Result.ok(null);
}

export function moveDivider(
	this w: Workspace,
	id: PaneId,
	axis: Axis,
	by: int32,
	whole: CellRect,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	if (by == 0) { return Result.err(WorkspaceError.CellsOutOfRange); }
	for (const frame of tab.root.ancestors(id, whole, w.dividerCells) ?? []) {
		if (frame.split.axis != axis) { continue; }
		if (frame.split.first.paneWith(id) === null) { continue; }
		w.shift(tab, frame, by);
		return Result.ok(null);
	}
	return Result.err(WorkspaceError.NoDivider);
}

export function toggleZoom(this w: Workspace): Result<void, WorkspaceError> {
	const tab = try w.currentTab();
	if (tab.zoomed !== null) {
		tab.zoomed = null;
	} else if (tab.root.kind == NodeKind.Split) {
		tab.zoomed = tab.focused;
	}
	return Result.ok(null);
}
