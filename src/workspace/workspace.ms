import {
	Axis,
	CellRect,
	DividerCells,
	Frame,
	MIN_PANE_CELLS,
	Node,
	NodeKind,
	Pane,
	PaneId,
	Placed,
	SessionId,
	TabId,
	along,
	ancestors,
	cellRect,
	firstCells,
	leaf,
	paneWith,
	swapLeaves,
	panes,
	place,
	resizeLimits,
	setFirstCells,
	withSplit,
	without,
} from "./tree";

export const DEFAULT_DIVIDER_CELLS: DividerCells = { cols: 1, rows: 1 };

export enum Direction {
	Left,
	Right,
	Up,
	Down,
}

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

export enum CommandKind {
	NewTab,
	CloseTab,
	GotoTab,
	CycleTab,
	MoveTab,
	RenameTab,
	Split,
	ClosePane,
	FocusPane,
	FocusDirection,
	CyclePane,
	Resize,
	MoveDivider,
	ToggleZoom,
	Fit,
	NewSession,
	SelectSession,
	RenameSession,
	SelectTab,
	SwapPanes,
}

export struct WorkspaceCommand = match (kind: CommandKind) {
	CommandKind.NewTab => {},
	CommandKind.CloseTab => { tab: TabId },
	CommandKind.GotoTab => { index: int32 },
	CommandKind.CycleTab => { by: int32 },
	CommandKind.MoveTab => { by: int32 },
	CommandKind.RenameTab => { tab: TabId, title: string | null },
	CommandKind.Split => { pane: PaneId, axis: Axis, before: boolean },
	CommandKind.ClosePane => { pane: PaneId },
	CommandKind.FocusPane => { pane: PaneId },
	CommandKind.FocusDirection => { direction: Direction, from: PaneId | null },
	CommandKind.CyclePane => { by: int32 },
	CommandKind.Resize => { direction: Direction, cells: int32 },
	CommandKind.MoveDivider => { pane: PaneId, axis: Axis, by: int32 },
	CommandKind.ToggleZoom => {},
	CommandKind.Fit => {},
	CommandKind.NewSession => { name: string | null },
	CommandKind.SelectSession => { session: SessionId },
	CommandKind.RenameSession => { session: SessionId, name: string },
	CommandKind.SelectTab => { tab: TabId },
	CommandKind.SwapPanes => { pane: PaneId, active: PaneId },
};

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

struct Snapshot {
	sessions: Session[];
	panes: PaneId[];
	tabs: TabEntry[];
	active: TabId | null;
	zooms: ZoomEntry[];
	focused: PaneId | null;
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
			if (seen.includes(p.id as int32)) { return Result.err(WorkspaceError.UnknownPane); }
			seen.push(p.id as int32);
			if (p.id as int32 > w.issuedPanes) { w.issuedPanes = p.id as int32; }
			if (p.focusedAt > w.clock) { w.clock = p.focusedAt; }
		}
		if (t.id as int32 > w.issuedTabs) { w.issuedTabs = t.id as int32; }
	}
	for (const x of sessions) {
		if (x.id as int32 > w.issuedSessions) { w.issuedSessions = x.id as int32; }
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
	return placed.map((p: Placed): Placed =>
		p.pane.id == zoomed ? { pane: p.pane, rect: whole } : p
	);
}

export function sessionWith(this w: Workspace, id: SessionId): Session | null {
	for (const session of w.sessions) {
		if (session.id == id) { return session; }
	}
	return null;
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

function tabIndex(this w: Workspace, id: TabId): int32 {
	for (let i: int32 = 0; i < w.tabs.length; i++) {
		if (w.tabs[i].id == id) { return i; }
	}
	return -1;
}

export function tabOf(this w: Workspace, id: PaneId): Tab | null {
	for (const tab of w.tabs) {
		if (tab.root.paneWith(id) !== null) { return tab; }
	}
	return null;
}

function wrapped(index: int32, count: int32): int32 {
	return ((index % count) + count) % count;
}

function touch(this w: Workspace, pane: Pane): void {
	w.clock += 1;
	pane.focusedAt = w.clock;
}

function focusIn(this w: Workspace, tab: Tab, id: PaneId): void {
	const pane = tab.root.paneWith(id);
	if (pane === null) { return; }
	tab.focused = id;
	w.touch(pane);
}

function issuePane(this w: Workspace, origin: PaneId | null): Pane {
	w.issuedPanes += 1;
	return {
		id: w.issuedPanes as PaneId,
		origin: origin,
		focusedAt: 0,
		rect: cellRect(0, 0, 0, 0),
	};
}

function newTabIn(this w: Workspace, session: Session): void {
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

function newSession(this w: Workspace, name: string | null, cols: int32, rows: int32): void {
	w.issuedSessions += 1;
	const session: Session = {
		id: w.issuedSessions as SessionId,
		name: name === null ? "" : name.trim(),
		active: null,
		cols: cols,
		rows: rows,
	};
	w.sessions.push(session);
	w.newTabIn(session);
}

function newTab(this w: Workspace, cols: int32, rows: int32): void {
	const session = w.activeSession();
	if (session === null) { w.newSession(null, cols, rows); }
	else { w.newTabIn(session); }
}

function closeTab(this w: Workspace, id: TabId): Result<void, WorkspaceError> {
	const index = w.tabIndex(id);
	if (index < 0) { return Result.err(WorkspaceError.UnknownTab); }
	const closing = w.tabs[index];
	const siblings = w.sessionTabs(closing.session);
	let at: int32 = 0;
	while (!(siblings[at].id == id)) { at += 1; }
	w.tabs = w.tabs.filter((tab: Tab): boolean => !(tab.id == id));
	const remaining = w.sessionTabs(closing.session);
	const session = w.sessionWith(closing.session);
	if (session === null) { throw new Error("tab has no session"); }
	if (remaining.length == 0) {
		w.sessions = w.sessions.filter((s: Session): boolean => !(s.id == session.id));
	} else if (session.active !== null && session.active == id) {
		session.active = remaining[Math.min(at, remaining.length - 1)].id;
	}
	const active = w.active;
	if (active !== null && active == id) {
		w.active = remaining.length > 0 ? session.active
			: w.tabs.length == 0 ? null : w.tabs[Math.min(index, w.tabs.length - 1)].id;
	}
	return Result.ok(null);
}

function moveTab(this w: Workspace, by: int32): void {
	const active = w.activeTab();
	if (active === null) { return; }
	const siblings = w.sessionTabs(active.session);
	let from: int32 = 0;
	while (!(siblings[from].id == active.id)) { from += 1; }
	const to = wrapped(from + by, siblings.length);
	const order = siblings.filter((tab: Tab): boolean => !(tab.id == active.id));
	order.splice(to, 0, active);
	let at: int32 = 0;
	w.tabs = w.tabs.map((tab: Tab): Tab => {
		if (!(tab.session == active.session)) { return tab; }
		const moved = order[at];
		at += 1;
		return moved;
	});
}

function split(
	this w: Workspace,
	id: PaneId,
	axis: Axis,
	before: boolean,
	cols: int32,
	rows: int32,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	const divider = w.dividerCells;
	for (const p of tab.root.place(cellRect(0, 0, cols, rows), divider)) {
		if (p.pane.id == id && p.rect.along(axis) < 2 * MIN_PANE_CELLS + divider.along(axis)) {
			return Result.err(WorkspaceError.NoRoomToSplit);
		}
	}
	const created = w.issuePane(id);
	tab.root = tab.root.withSplit(id, created, axis, before);
	tab.zoomed = null;
	w.focusIn(tab, created.id);
	return Result.ok(null);
}

function center2(r: CellRect): [int32, int32] {
	return [2 * r.x + r.cols, 2 * r.y + r.rows];
}

function nearest(placed: Placed[], from: CellRect): Pane {
	const [cx, cy] = center2(from);
	let best = placed[0];
	let bestDistance: int64 = -1;
	for (const p of placed) {
		const [x, y] = center2(p.rect);
		const dx = (x - cx) as int64;
		const dy = (y - cy) as int64;
		const distance = dx * dx + dy * dy;
		if (
			bestDistance < 0 ||
			distance < bestDistance ||
			(distance == bestDistance && p.pane.focusedAt > best.pane.focusedAt)
		) {
			best = p;
			bestDistance = distance;
		}
	}
	return best.pane;
}

function closePane(
	this w: Workspace,
	id: PaneId,
	cols: int32,
	rows: int32,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	const whole = cellRect(0, 0, cols, rows);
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
	let from = whole;
	for (const p of old) {
		if (p.pane.id == id) { from = p.rect; }
	}
	const next = nearest(rest.place(whole, w.dividerCells), from);
	w.focusIn(tab, next.id);
	return Result.ok(null);
}

function focusPane(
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

function touches(
	from: CellRect,
	to: CellRect,
	d: Direction,
	gap: DividerCells,
): boolean {
	return match (d) {
		Direction.Left => to.x + to.cols + gap.cols == from.x,
		Direction.Right => from.x + from.cols + gap.cols == to.x,
		Direction.Up => to.y + to.rows + gap.rows == from.y,
		Direction.Down => from.y + from.rows + gap.rows == to.y,
	};
}

function overlap(from: CellRect, to: CellRect, d: Direction): int32 {
	if (d == Direction.Left || d == Direction.Right) {
		return Math.min(from.y + from.rows, to.y + to.rows) -
			Math.max(from.y, to.y);
	}
	return Math.min(from.x + from.cols, to.x + to.cols) - Math.max(from.x, to.x);
}

function neighbour(
	placed: Placed[],
	id: PaneId,
	d: Direction,
	gap: DividerCells,
): Pane | null {
	let from: CellRect | null = null;
	for (const p of placed) {
		if (p.pane.id == id) { from = p.rect; }
	}
	if (from === null) { return null; }
	let best: Pane | null = null;
	let bestOverlap: int32 = 0;
	for (const p of placed) {
		if (!touches(from, p.rect, d, gap)) { continue; }
		const shared = overlap(from, p.rect, d);
		if (shared <= 0) { continue; }
		if (
			best === null ||
			shared > bestOverlap ||
			(shared == bestOverlap && p.pane.focusedAt > best.focusedAt)
		) {
			best = p.pane;
			bestOverlap = shared;
		}
	}
	return best;
}

// Past the edge a move wraps, as tmux does: to the farthest pane on the other side that shares the row
// (left, right) or column (up, down). A pane alone along that axis has nowhere to go, so the key stays
// with its program.
function wrapTarget(placed: Placed[], id: PaneId, d: Direction): Pane | null {
	let from: CellRect | null = null;
	for (const p of placed) {
		if (p.pane.id == id) { from = p.rect; }
	}
	if (from === null) { return null; }
	const far = (r: CellRect): int32 => match (d) {
		Direction.Left => r.x,
		Direction.Right => -r.x,
		Direction.Up => r.y,
		Direction.Down => -r.y,
	};
	let best: Placed | null = null;
	for (const p of placed) {
		if (p.pane.id == id || overlap(from, p.rect, d) <= 0) { continue; }
		const b = best;
		if (b === null || far(p.rect) > far(b.rect) ||
			(far(p.rect) == far(b.rect) && overlap(from, p.rect, d) > overlap(from, b.rect, d)) ||
			(far(p.rect) == far(b.rect) && overlap(from, p.rect, d) == overlap(from, b.rect, d) &&
				p.pane.focusedAt > b.pane.focusedAt)) {
			best = p;
		}
	}
	return best?.pane ?? null;
}

function toward(placed: Placed[], id: PaneId, d: Direction, gap: DividerCells): Pane | null {
	return neighbour(placed, id, d, gap) ?? wrapTarget(placed, id, d);
}

function focusDirection(
	this w: Workspace,
	tab: Tab,
	d: Direction,
	cols: int32,
	rows: int32,
): void {
	if (tab.zoomed !== null) { return; }
	const placed = tab.root.place(cellRect(0, 0, cols, rows), w.dividerCells);
	const target = toward(placed, tab.focused, d, w.dividerCells);
	if (target === null) { return; }
	w.focusIn(tab, target.id);
}

function focusFrom(this w: Workspace, from: PaneId, d: Direction): Result<void, WorkspaceError> {
	const tab = w.tabOf(from);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	const session = w.sessionWith(tab.session);
	if (session === null) { throw new Error("tab has no session"); }
	w.active = tab.id;
	if (tab.zoomed !== null) { return Result.ok(null); }
	const placed = tab.root.place(cellRect(0, 0, session.cols, session.rows), w.dividerCells);
	const target = toward(placed, from, d, w.dividerCells);
	if (target === null) { return Result.ok(null); }
	w.focusIn(tab, target.id);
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
	for (const d of [Direction.Left, Direction.Right, Direction.Up, Direction.Down]) {
		if (toward(placed, pane, d, w.dividerCells) !== null) { open = open.incl(d); }
	}
	return open;
}

function cyclePane(this w: Workspace, tab: Tab, by: int32): void {
	const order = tab.root.panes();
	if (order.length < 2 || tab.zoomed !== null) { return; }
	let at: int32 = 0;
	for (let i: int32 = 0; i < order.length; i++) {
		if (order[i].id == tab.focused) { at = i; }
	}
	const next = order[wrapped(at + by, order.length)];
	if (next.id == tab.focused) { return; }
	w.focusIn(tab, next.id);
}

function axisOf(d: Direction): Axis {
	return match (d) {
		Direction.Left | Direction.Right => Axis.SideBySide,
		Direction.Up | Direction.Down => Axis.Stacked,
	};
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

function resize(
	this w: Workspace,
	tab: Tab,
	d: Direction,
	cells: int32,
	cols: int32,
	rows: int32,
): void {
	const axis = axisOf(d);
	const whole = cellRect(0, 0, cols, rows);
	const frames = tab.root.ancestors(tab.focused, whole, w.dividerCells);
	if (frames === null) { return; }
	for (const frame of frames) {
		if (frame.split.axis != axis) { continue; }
		const back = d == Direction.Left || d == Direction.Up;
		w.shift(tab, frame, back ? -cells : cells);
		return;
	}
}

function moveDivider(
	this w: Workspace,
	id: PaneId,
	axis: Axis,
	by: int32,
	cols: int32,
	rows: int32,
): Result<void, WorkspaceError> {
	const tab = w.tabOf(id);
	if (tab === null) { return Result.err(WorkspaceError.UnknownPane); }
	if (by == 0) { return Result.err(WorkspaceError.CellsOutOfRange); }
	const whole = cellRect(0, 0, cols, rows);
	for (const frame of tab.root.ancestors(id, whole, w.dividerCells) ?? []) {
		if (frame.split.axis != axis) { continue; }
		if (frame.split.first.paneWith(id) === null) { continue; }
		w.shift(tab, frame, by);
		return Result.ok(null);
	}
	return Result.err(WorkspaceError.NoDivider);
}

function toggleZoom(this w: Workspace, tab: Tab): void {
	if (tab.zoomed !== null) {
		tab.zoomed = null;
		return;
	}
	if (tab.root.kind == NodeKind.Split) { tab.zoomed = tab.focused; }
}

function run(
	this w: Workspace,
	c: WorkspaceCommand,
	cols: int32,
	rows: int32,
): Result<void, WorkspaceError> {
	if (c.kind == CommandKind.SelectTab) {
		const tab = w.tabWith(c.tab);
		if (tab === null) { return Result.err(WorkspaceError.UnknownTab); }
		w.active = tab.id;
		return Result.ok(null);
	}
	if (c.kind == CommandKind.NewSession) {
		if (c.name !== null && c.name.trim() == "") { return Result.err(WorkspaceError.EmptySessionName); }
		w.newSession(c.name, cols, rows);
		return Result.ok(null);
	}
	if (c.kind == CommandKind.SelectSession || c.kind == CommandKind.RenameSession) {
		const session = w.sessionWith(c.session);
		if (session === null) { return Result.err(WorkspaceError.UnknownSession); }
		if (c.kind == CommandKind.RenameSession) {
			if (c.name.trim() == "") { return Result.err(WorkspaceError.EmptySessionName); }
			session.name = c.name.trim();
		} else {
			w.active = session.active;
		}
		return Result.ok(null);
	}
	if (c.kind == CommandKind.NewTab) {
		w.newTab(cols, rows);
		return Result.ok(null);
	}
	if (c.kind == CommandKind.CloseTab) { return w.closeTab(c.tab); }
	if (c.kind == CommandKind.RenameTab) {
		const tab = w.tabWith(c.tab);
		if (tab === null) { return Result.err(WorkspaceError.UnknownTab); }
		tab.title = c.title;
		return Result.ok(null);
	}
	if (c.kind == CommandKind.Split) {
		return w.split(c.pane, c.axis, c.before, cols, rows);
	}
	if (c.kind == CommandKind.ClosePane) {
		return w.closePane(c.pane, cols, rows);
	}
	if (c.kind == CommandKind.SwapPanes) {
		const tab = w.activeTab();
		if (tab === null || tab.focused != c.active) { return Result.err(WorkspaceError.UnknownPane); }
		const a = tab.root.paneWith(c.active);
		const b = tab.root.paneWith(c.pane);
		if (a === null || b === null) { return Result.err(WorkspaceError.UnknownPane); }
		tab.root = tab.root.swapLeaves(a, b);
		return Result.ok(null);
	}
	if (c.kind == CommandKind.FocusPane) { return w.focusPane(c.pane); }
	if (c.kind == CommandKind.MoveDivider) {
		return w.moveDivider(c.pane, c.axis, c.by, cols, rows);
	}
	if (c.kind == CommandKind.Fit) { return Result.ok(null); }
	if (c.kind == CommandKind.GotoTab) {
		const session = w.activeSession();
		const tabs = session === null ? [] : w.sessionTabs(session.id);
		if (c.index < 0 || c.index >= tabs.length) {
			return Result.err(WorkspaceError.NoTabAtIndex);
		}
		w.active = tabs[c.index].id;
		return Result.ok(null);
	}
	if (c.kind == CommandKind.FocusDirection) {
		const from = c.from;
		if (from !== null) { return w.focusFrom(from, c.direction); }
	}
	const tab = w.activeTab();
	if (tab === null) { return Result.err(WorkspaceError.EmptyWorkspace); }
	if (c.kind == CommandKind.CycleTab) {
		const tabs = w.sessionTabs(tab.session);
		let at: int32 = 0;
		while (!(tabs[at].id == tab.id)) { at += 1; }
		w.active = tabs[wrapped(at + c.by, tabs.length)].id;
	} else if (c.kind == CommandKind.MoveTab) {
		w.moveTab(c.by);
	} else if (c.kind == CommandKind.FocusDirection) {
		w.focusDirection(tab, c.direction, cols, rows);
	} else if (c.kind == CommandKind.CyclePane) {
		w.cyclePane(tab, c.by);
	} else if (c.kind == CommandKind.Resize) {
		if (c.cells < 1) { return Result.err(WorkspaceError.CellsOutOfRange); }
		w.resize(tab, c.direction, c.cells, cols, rows);
	} else if (c.kind == CommandKind.ToggleZoom) {
		w.toggleZoom(tab);
	}
	return Result.ok(null);
}

function snapshot(this w: Workspace): Snapshot {
	const ids: PaneId[] = [];
	const entries: TabEntry[] = [];
	const zooms: ZoomEntry[] = [];
	for (const tab of w.tabs) {
		for (const pane of tab.root.panes()) { ids.push(pane.id); }
		entries.push({ id: tab.id, title: tab.title });
		zooms.push({ tab: tab.id, pane: tab.zoomed });
	}
	return {
		sessions: w.sessions.map((s: Session): Session => ({
			id: s.id, name: s.name, active: s.active, cols: s.cols, rows: s.rows,
		})),
		panes: ids,
		tabs: entries,
		active: w.active,
		zooms: zooms,
		focused: w.focusedPane(),
	};
}

function holds(ids: PaneId[], id: PaneId): boolean {
	for (const known of ids) {
		if (known == id) { return true; }
	}
	return false;
}

function sameId(a: PaneId | null, b: PaneId | null): boolean {
	if (a === null || b === null) { return a === null && b === null; }
	return a == b;
}

function sameTabs(a: Snapshot, b: Snapshot): boolean {
	if (a.sessions.length != b.sessions.length) { return false; }
	for (let i: int32 = 0; i < a.sessions.length; i++) {
		const x = a.sessions[i];
		const y = b.sessions[i];
		if (!(x.id == y.id) || x.name != y.name) { return false; }
		if (x.active === null || y.active === null) {
			if (!(x.active === null && y.active === null)) { return false; }
		} else if (!(x.active == y.active)) { return false; }
	}
	if (a.tabs.length != b.tabs.length) { return false; }
	const x = a.active;
	const y = b.active;
	if (x === null || y === null) {
		if (!(x === null && y === null)) { return false; }
	} else if (!(x == y)) { return false; }
	for (let i: int32 = 0; i < a.tabs.length; i++) {
		if (!(a.tabs[i].id == b.tabs[i].id)) { return false; }
		if (a.tabs[i].title != b.tabs[i].title) { return false; }
	}
	return true;
}

function zoomBefore(before: Snapshot, tab: TabId): PaneId | null {
	for (const z of before.zooms) {
		if (z.tab == tab) { return z.pane; }
	}
	return null;
}

function changes(
	this w: Workspace,
	before: Snapshot,
	cols: int32,
	rows: int32,
): WorkspaceEvent[] {
	const after = w.snapshot();
	const events: WorkspaceEvent[] = [];
	for (const id of before.panes) {
		if (!holds(after.panes, id)) {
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
	const resized: WorkspaceEvent[] = [];
	for (const tab of w.tabs) {
		const session = w.sessionWith(tab.session);
		if (session === null) { throw new Error("tab has no session"); }
		for (const p of tab.layout(session.cols, session.rows, w.dividerCells)) {
			if (!holds(before.panes, p.pane.id)) {
				events.push({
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
	for (const e of resized) { events.push(e); }
	for (const z of after.zooms) {
		if (!sameId(zoomBefore(before, z.tab), z.pane)) {
			events.push({ kind: EventKind.ZoomChanged, tab: z.tab, pane: z.pane });
		}
	}
	const focused = after.focused;
	if (focused !== null && !sameId(before.focused, focused)) {
		events.push({ kind: EventKind.FocusChanged, pane: focused });
	}
	if (before.tabs.length > 0 && after.tabs.length == 0) {
		events.push({ kind: EventKind.WorkspaceEmpty });
	}
	return events;
}

export function apply(
	this w: Workspace,
	c: WorkspaceCommand,
	cols: int32,
	rows: int32,
): Result<WorkspaceEvent[], WorkspaceError> {
	if (cols < 1 || rows < 1) {
		return Result.err(WorkspaceError.SizeOutOfRange);
	}
	const before = w.snapshot();
	try w.run(c, cols, rows);
	const selected = w.activeSession();
	if (selected !== null) {
		selected.active = w.active;
		selected.cols = cols;
		selected.rows = rows;
	}
	return Result.ok(w.changes(before, cols, rows));
}
