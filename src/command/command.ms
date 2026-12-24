import { Action } from "../input/bindings";
import { Step, Unit } from "../select/select";
import { Axis, PaneId } from "../workspace/tree";
import { Direction } from "../workspace/workspace";
import { HostId, HostPane, HostSession, HostTab } from "../workspace/hosted";

export enum FontChange {
	Increase,
	Decrease,
	Reset,
}

export enum AppCommandKind {
	FontSize,
	SplitPane,
	ClosePane,
	FocusPane,
	FocusDirection,
	CyclePane,
	ResizePane,
	ZoomPane,
	MoveDivider,
	NewTab,
	CloseTab,
	SelectTab,
	GotoTab,
	CycleTab,
	MoveTab,
	RenameTab,
	ToggleSidebar,
	PickHost,
	AddHost,
	RemoveHost,
	ChooseHost,
	SubmitHost,
	DismissHostDialog,
	ConfirmClose,
	CancelClose,
	StepHostChoice,
	EditHostLabel,
	EditHostAddress,
	DismissNotice,
	CloseWindow,
	OpenConfig,
	ReloadConfig,
	NewSession,
	SelectSession,
	RenameSession,
	CloseTabAt,
	BeginTabRename,
	SetTabTitle,
	CancelTabRename,
	ResizeSidebar,
	StartWindowDrag,
	TitleBarDoubleClick,
	MinimizeWindow,
	ToggleMaximizeWindow,
	PlaceMaximizeButton,
	FindAgent,
	FocusNextDoneAgent,
	FilterAgents,
	StepAgent,
	PaneAction,
	SwapPanes,
	SendText,
	SelectAt,
	SelectAtCursor,
	AdjustSelection,
	ClearSelection,
	ChooseAgent,
	DismissAgentFinder,
	DismissPaneMenu,
	ViewCommand,
	SyncSession,
	ToggleLayoutNode,
	ShowLayoutNode,
	SelectLayoutChild,
	ResizeLayoutNode,
}

export struct AppCommand = match (kind: AppCommandKind) {
	AppCommandKind.FontSize => { change: FontChange },
	AppCommandKind.SplitPane => { pane: HostPane | null, axis: Axis, before: boolean },
	AppCommandKind.ClosePane => { pane: HostPane | null },
	AppCommandKind.FocusPane => { pane: HostPane },
	AppCommandKind.FocusDirection => { direction: Direction },
	AppCommandKind.CyclePane => { by: int32 },
	AppCommandKind.ResizePane => { direction: Direction },
	AppCommandKind.ZoomPane => { pane: HostPane | null },
	AppCommandKind.MoveDivider => { host: HostId, pane: PaneId, axis: Axis, by: int32 },
	AppCommandKind.NewTab => { host: HostId | null },
	AppCommandKind.CloseTab => {},
	AppCommandKind.SelectTab => { tab: HostTab },
	AppCommandKind.GotoTab => { index: int32 },
	AppCommandKind.CycleTab => { by: int32 },
	AppCommandKind.MoveTab => { by: int32 },
	AppCommandKind.RenameTab => {},
	AppCommandKind.ToggleSidebar => {},
	AppCommandKind.PickHost => {},
	AppCommandKind.AddHost => {},
	AppCommandKind.RemoveHost => {},
	AppCommandKind.ChooseHost => { host: HostId },
	AppCommandKind.SubmitHost => { label: string, address: string },
	AppCommandKind.DismissHostDialog => {},
	AppCommandKind.ConfirmClose => {},
	AppCommandKind.CancelClose => {},
	AppCommandKind.StepHostChoice => { by: int32 },
	AppCommandKind.EditHostLabel => { label: string },
	AppCommandKind.EditHostAddress => { address: string },
	AppCommandKind.DismissNotice => { pane: HostPane },
	AppCommandKind.CloseWindow => {},
	AppCommandKind.OpenConfig => {},
	AppCommandKind.ReloadConfig => {},
	AppCommandKind.NewSession => { host: HostId | null, name: string | null },
	AppCommandKind.SelectSession => { session: HostSession },
	AppCommandKind.RenameSession => { session: HostSession, name: string },
	AppCommandKind.CloseTabAt => { tab: HostTab },
	AppCommandKind.BeginTabRename => { tab: HostTab },
	AppCommandKind.SetTabTitle => { tab: HostTab, title: string | null },
	AppCommandKind.CancelTabRename => {},
	AppCommandKind.ResizeSidebar => { cols: int32 },
	AppCommandKind.StartWindowDrag => {},
	AppCommandKind.TitleBarDoubleClick => {},
	AppCommandKind.MinimizeWindow => {},
	AppCommandKind.ToggleMaximizeWindow => {},
	AppCommandKind.PlaceMaximizeButton => {
		x: float64,
		y: float64,
		width: float64,
		height: float64,
	},
	AppCommandKind.FindAgent => {},
	AppCommandKind.FocusNextDoneAgent => {},
	AppCommandKind.FilterAgents => { filter: string },
	AppCommandKind.StepAgent => { by: int32 },
	AppCommandKind.ChooseAgent => { pane: HostPane },
	AppCommandKind.DismissAgentFinder => {},
	AppCommandKind.PaneAction => { pane: HostPane | null, action: Action },
	AppCommandKind.SwapPanes => { pane: HostPane, target: PaneId },
	AppCommandKind.SendText => { pane: HostPane, text: string },
	AppCommandKind.DismissPaneMenu => {},
	AppCommandKind.SelectAt => { pane: HostPane, row: int32, col: int32, unit: Unit },
	AppCommandKind.SelectAtCursor => { pane: HostPane, unit: Unit },
	AppCommandKind.AdjustSelection => { pane: HostPane, step: Step },
	AppCommandKind.ClearSelection => { pane: HostPane },
	AppCommandKind.ViewCommand => { view: string, command: string },
	AppCommandKind.SyncSession => { session: HostSession },
	AppCommandKind.ToggleLayoutNode => { id: string },
	AppCommandKind.ShowLayoutNode => { id: string, shown: boolean },
	AppCommandKind.SelectLayoutChild => { stack: string, child: string },
	AppCommandKind.ResizeLayoutNode => { id: string, px: float64 | null, weight: float64 | null },
};

export function viewCommandNamed(name: string): Result<AppCommand | null, string> {
	const dot = name.indexOf(".");
	if (dot < 0) { return Result.ok(null); }
	const view = name.slice(0, dot);
	const command = name.slice(dot + 1);
	if (view == "") { return Result.err(`"${name}" names no view before the dot`); }
	if (command == "") { return Result.err(`"${name}" names no command for the ${view} view`); }
	return Result.ok({ kind: AppCommandKind.ViewCommand, view: view, command: command });
}

export struct CommandEntry {
	name: string;
	args: string[];
	optional: boolean;
}

export function paneCommandOf(action: Action): AppCommand | null {
	return match (action) {
		Action.Copy | Action.Paste | Action.SelectAll | Action.ClearScrollback |
		Action.LineUp | Action.LineDown | Action.PageUp | Action.PageDown |
		Action.Top | Action.Bottom | Action.PromptUp | Action.PromptDown =>
			({ kind: AppCommandKind.PaneAction, pane: null, action: action }),
		_ => null,
	};
}

export function commandOf(action: Action): AppCommand | null {
	match (action) {
		Action.CloseWindow => { return { kind: AppCommandKind.CloseWindow }; },
		Action.OpenConfig => { return { kind: AppCommandKind.OpenConfig }; },
		Action.ReloadConfig => { return { kind: AppCommandKind.ReloadConfig }; },
		Action.IncreaseFontSize => { return { kind: AppCommandKind.FontSize, change: FontChange.Increase }; },
		Action.DecreaseFontSize => { return { kind: AppCommandKind.FontSize, change: FontChange.Decrease }; },
		Action.ResetFontSize => { return { kind: AppCommandKind.FontSize, change: FontChange.Reset }; },
		Action.SplitRight => { return { kind: AppCommandKind.SplitPane, axis: Axis.SideBySide, before: false, pane: null }; },
		Action.SplitDown => { return { kind: AppCommandKind.SplitPane, axis: Axis.Stacked, before: false, pane: null }; },
		Action.SplitLeft => { return { kind: AppCommandKind.SplitPane, axis: Axis.SideBySide, before: true, pane: null }; },
		Action.SplitUp => { return { kind: AppCommandKind.SplitPane, axis: Axis.Stacked, before: true, pane: null }; },
		Action.ClosePane => { return { kind: AppCommandKind.ClosePane, pane: null }; },
		Action.FocusPaneLeft => { return { kind: AppCommandKind.FocusDirection, direction: Direction.Left }; },
		Action.FocusPaneRight => { return { kind: AppCommandKind.FocusDirection, direction: Direction.Right }; },
		Action.FocusPaneUp => { return { kind: AppCommandKind.FocusDirection, direction: Direction.Up }; },
		Action.FocusPaneDown => { return { kind: AppCommandKind.FocusDirection, direction: Direction.Down }; },
		Action.FocusPanePrevious => { return { kind: AppCommandKind.CyclePane, by: -1 }; },
		Action.FocusPaneNext => { return { kind: AppCommandKind.CyclePane, by: 1 }; },
		Action.ResizePaneLeft => { return { kind: AppCommandKind.ResizePane, direction: Direction.Left }; },
		Action.ResizePaneRight => { return { kind: AppCommandKind.ResizePane, direction: Direction.Right }; },
		Action.ResizePaneUp => { return { kind: AppCommandKind.ResizePane, direction: Direction.Up }; },
		Action.ResizePaneDown => { return { kind: AppCommandKind.ResizePane, direction: Direction.Down }; },
		Action.TogglePaneZoom => { return { kind: AppCommandKind.ZoomPane, pane: null }; },
		Action.NewTab => { return { kind: AppCommandKind.NewTab, host: null }; },
		Action.CloseTab => { return { kind: AppCommandKind.CloseTab }; },
		Action.PreviousTab => { return { kind: AppCommandKind.CycleTab, by: -1 }; },
		Action.NextTab => { return { kind: AppCommandKind.CycleTab, by: 1 }; },
		Action.GotoTab1 => { return { kind: AppCommandKind.GotoTab, index: 0 }; },
		Action.GotoTab2 => { return { kind: AppCommandKind.GotoTab, index: 1 }; },
		Action.GotoTab3 => { return { kind: AppCommandKind.GotoTab, index: 2 }; },
		Action.GotoTab4 => { return { kind: AppCommandKind.GotoTab, index: 3 }; },
		Action.GotoTab5 => { return { kind: AppCommandKind.GotoTab, index: 4 }; },
		Action.GotoTab6 => { return { kind: AppCommandKind.GotoTab, index: 5 }; },
		Action.GotoTab7 => { return { kind: AppCommandKind.GotoTab, index: 6 }; },
		Action.GotoTab8 => { return { kind: AppCommandKind.GotoTab, index: 7 }; },
		Action.GotoTab9 => { return { kind: AppCommandKind.GotoTab, index: 8 }; },
		Action.MoveTabLeft => { return { kind: AppCommandKind.MoveTab, by: -1 }; },
		Action.MoveTabRight => { return { kind: AppCommandKind.MoveTab, by: 1 }; },
		Action.RenameTab => { return { kind: AppCommandKind.RenameTab }; },
		Action.ToggleSidebar => { return { kind: AppCommandKind.ToggleSidebar }; },
		Action.NewTabOnHost => { return { kind: AppCommandKind.PickHost }; },
		Action.AddRemoteHost => { return { kind: AppCommandKind.AddHost }; },
		Action.RemoveRemoteHost => { return { kind: AppCommandKind.RemoveHost }; },
		Action.FindAgent => { return { kind: AppCommandKind.FindAgent }; },
		Action.FocusNextDoneAgent => { return { kind: AppCommandKind.FocusNextDoneAgent }; },
		Action.SendText |
		Action.ViewCommand |
		Action.Copy |
		Action.Paste |
		Action.SelectAll |
		Action.ClearScrollback |
		Action.LineUp |
		Action.LineDown |
		Action.PageUp |
		Action.PageDown |
		Action.Top |
		Action.Bottom |
		Action.PromptUp |
		Action.PromptDown => { return null; },
	}
}

test "the ninth tab key goes to the tab at index 8" {
	const c = commandOf(Action.GotoTab9);
	assert c !== null;
	if (c !== null && c.kind == AppCommandKind.GotoTab) { assert c.index == 8; } else { assert false; }
}

test "an action the pane runs itself is no app command" {
	assert commandOf(Action.Copy) === null;
	assert commandOf(Action.PageUp) === null;
	assert commandOf(Action.SendText) === null;
}

test "a view command names one of the views views.ms gives and a command for it" {
	const sent = viewCommandNamed("sidebar.refresh");
	assert sent.ok && sent.value !== null, sent.ok ? "no command" : sent.error;
	const c = sent.value;
	if (c !== null && c.kind == AppCommandKind.ViewCommand) {
		assert c.view == "sidebar" && c.command == "refresh", `${c.view}|${c.command}`;
	} else { assert false; }
	const dotted = viewCommandNamed("statusBar.go.on");
	const d = dotted.ok ? dotted.value : null;
	if (d !== null && d.kind == AppCommandKind.ViewCommand) {
		assert d.view == "statusBar" && d.command == "go.on", `${d.view}|${d.command}`;
	} else { assert false; }
	const plain = viewCommandNamed("copy");
	assert plain.ok && plain.value === null;
	const registered = viewCommandNamed("footer.refresh");
	const r = registered.ok ? registered.value : null;
	if (r !== null && r.kind == AppCommandKind.ViewCommand) {
		assert r.view == "footer" && r.command == "refresh", `${r.view}|${r.command}`;
	} else { assert false, registered.ok ? "not a view command" : registered.error; }
	const nameless = viewCommandNamed(".refresh");
	assert !nameless.ok && nameless.error.includes("names no view"), nameless.ok ? "sent" : nameless.error;
	const empty = viewCommandNamed("sidebar.");
	assert !empty.ok && empty.error.includes("names no command"), empty.ok ? "sent" : empty.error;
}

test "host dialog commands keep the submitted fields and the chosen host" {
	const submit: AppCommand = {
		kind: AppCommandKind.SubmitHost,
		label: "build",
		address: "user@build",
	};
	assert submit.kind == AppCommandKind.SubmitHost;
	if (submit.kind == AppCommandKind.SubmitHost) {
		assert submit.label == "build" && submit.address == "user@build";
	}
	const chosen: AppCommand = {
		kind: AppCommandKind.ChooseHost, host: 7 as HostId,
	};
	assert chosen.kind == AppCommandKind.ChooseHost;
	if (chosen.kind == AppCommandKind.ChooseHost) {
		assert chosen.host == (7 as HostId);
	}
}
