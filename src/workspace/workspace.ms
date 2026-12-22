import { WorkspaceEvent, changesSince, snapshot } from "./events";
import { Workspace, WorkspaceError, activeSession } from "./model";
import { Direction } from "./neighbours";
import {
	closePane,
	cyclePane,
	focusDirection,
	focusPane,
	moveDivider,
	resize,
	split,
	swapPanes,
	toggleZoom,
} from "./splits";
import {
	closeTab,
	cycleTab,
	gotoTab,
	moveTab,
	newSession,
	newTab,
	renameSession,
	renameTab,
	selectSession,
	selectTab,
} from "./tabs";
import { Axis, CellRect, PaneId, SessionId, TabId, cellRect } from "./tree";

export { EventKind, TabEntry, WorkspaceEvent } from "./events";
export {
	DEFAULT_DIVIDER_CELLS,
	Session,
	Tab,
	Workspace,
	WorkspaceError,
	activeSession,
	activeTab,
	create,
	focusedPane,
	layout,
	restored,
	sessionTabs,
	sessionWith,
	tabOf,
	tabWith,
} from "./model";
export { Direction } from "./neighbours";
export { openSides } from "./splits";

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

function run(
	this w: Workspace,
	c: WorkspaceCommand,
	whole: CellRect,
): Result<void, WorkspaceError> {
	return match (c.kind) {
		CommandKind.NewTab => {
			w.newTab(whole);
			Result.ok(null);
		},
		CommandKind.CloseTab => w.closeTab(c.tab),
		CommandKind.GotoTab => w.gotoTab(c.index),
		CommandKind.CycleTab => w.cycleTab(c.by),
		CommandKind.MoveTab => w.moveTab(c.by),
		CommandKind.RenameTab => w.renameTab(c.tab, c.title),
		CommandKind.Split => w.split(c.pane, c.axis, c.before, whole),
		CommandKind.ClosePane => w.closePane(c.pane, whole),
		CommandKind.FocusPane => w.focusPane(c.pane),
		CommandKind.FocusDirection => w.focusDirection(c.direction, c.from, whole),
		CommandKind.CyclePane => w.cyclePane(c.by),
		CommandKind.Resize => w.resize(c.direction, c.cells, whole),
		CommandKind.MoveDivider => w.moveDivider(c.pane, c.axis, c.by, whole),
		CommandKind.ToggleZoom => w.toggleZoom(),
		CommandKind.Fit => Result.ok(null),
		CommandKind.NewSession => w.newSession(c.name, whole),
		CommandKind.SelectSession => w.selectSession(c.session),
		CommandKind.RenameSession => w.renameSession(c.session, c.name),
		CommandKind.SelectTab => w.selectTab(c.tab),
		CommandKind.SwapPanes => w.swapPanes(c.pane, c.active),
	};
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
	try w.run(c, cellRect(0, 0, cols, rows));
	const selected = w.activeSession();
	if (selected !== null) {
		selected.active = w.active;
		selected.cols = cols;
		selected.rows = rows;
	}
	return Result.ok(w.changesSince(before));
}
