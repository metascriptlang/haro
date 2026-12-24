import { Action } from "../../input/bindings";
import {
	AppCommand,
	AppCommandKind,
	commandOf,
	viewCommandNamed,
} from "../../command/command";
import { SelectOp } from "../../select/select";
import { CommandKind } from "../../workspace/workspace";
import {
	editAddress,
	editLabel,
	step,
} from "../components/features/hosts/hostDialogModel";
import { dismissNotice } from "../components/features/notice/noticeModel";
import { dismiss } from "../components/features/workspace/paneMenuModel";
import {
	chooseAgent,
	dismissAgentFinder,
	filterAgents,
	focusNextDoneAgent,
	stepAgent,
	toggleAgentFinder,
} from "./agentCommands";
import {
	askClosePane,
	askCloseTab,
	cancelled,
	closeWindow,
	confirmed,
} from "./closing";
import { resizeSidebar, stepFontSize, toggleSidebar } from "./fit";
import {
	askHost,
	askNewHost,
	askRemoveHost,
	chooseHost,
	shutHostDialog,
	submitHost,
} from "./hostDialogCommands";
import {
	setLayoutSize,
	showLayoutNode,
	showStackChild,
	toggleLayoutNode,
} from "./layoutTweaks";
import {
	focusPane,
	moveDivider,
	performIn,
	resizePane,
	selectIn,
	sendText,
	split,
	swapPane,
	zoomPane,
} from "./paneCommands";
import { send } from "./send";
import {
	newSession,
	renameSession,
	selectSession,
	syncSession,
} from "./sessionCommands";
import {
	beginTabRename,
	cancelTabRename,
	cycleTab,
	gotoTab,
	newTabOn,
	renameActiveTab,
	selectTab,
	setTabTitle,
} from "./tabCommands";
import { WorkspaceView, paneAt, shownHost } from "./view";

function runViewCommand(
	this v: WorkspaceView,
	view: string,
	command: string,
): void {
	const sent = v.host.viewCommand(view, command);
	if (!sent.ok) { v.host.report.note(sent.error); }
}

export function run(this v: WorkspaceView, c: AppCommand): void {
	match (c.kind) {
		AppCommandKind.CloseWindow => v.closeWindow(),
		AppCommandKind.StartWindowDrag => v.host.startWindowDrag(),
		AppCommandKind.TitleBarDoubleClick => v.host.titleBarDoubleClick(),
		AppCommandKind.MinimizeWindow => v.host.minimizeWindow(),
		AppCommandKind.ToggleMaximizeWindow => v.host.toggleMaximizeWindow(),
		AppCommandKind.PlaceMaximizeButton =>
			v.host.placeMaximizeButton(c.x, c.y, c.width, c.height),
		AppCommandKind.OpenConfig => v.host.openConfig(),
		AppCommandKind.ReloadConfig => v.host.reloadConfig(),
		AppCommandKind.FontSize => v.stepFontSize(c.change),
		AppCommandKind.SplitPane => v.split(c.axis, c.before, c.pane),
		AppCommandKind.ClosePane => v.askClosePane(c.pane),
		AppCommandKind.FocusPane => v.focusPane(c.pane),
		AppCommandKind.FocusDirection => v.send({
			kind: CommandKind.FocusDirection,
			direction: c.direction,
			from: null,
		}),
		AppCommandKind.CyclePane => v.send({
			kind: CommandKind.CyclePane,
			by: c.by,
		}),
		AppCommandKind.ResizePane => v.resizePane(c.direction),
		AppCommandKind.ZoomPane => v.zoomPane(c.pane),
		AppCommandKind.MoveDivider => v.moveDivider(c.host, c.pane, c.axis, c.by),
		AppCommandKind.SwapPanes => v.swapPane(c.pane, c.target),
		AppCommandKind.DismissPaneMenu => v.paneMenu.dismiss(),
		AppCommandKind.PaneAction => v.performIn(c.pane, c.action),
		AppCommandKind.SendText => v.sendText(c.pane, c.text),
		AppCommandKind.SelectAt => v.selectIn(c.pane, "select", {
			op: SelectOp.At,
			at: { row: c.row, col: c.col },
			unit: c.unit,
		}),
		AppCommandKind.SelectAtCursor => v.selectIn(c.pane, "select_at_cursor", {
			op: SelectOp.AtCursor,
			unit: c.unit,
		}),
		AppCommandKind.AdjustSelection => v.selectIn(c.pane, "adjust_selection", {
			op: SelectOp.Adjust,
			step: c.step,
		}),
		AppCommandKind.ClearSelection => v.selectIn(c.pane, "clear_selection", {
			op: SelectOp.Clear,
		}),
		AppCommandKind.DismissNotice => {
			v.paneAt(c.pane)?.model.notice.dismissNotice();
		},
		AppCommandKind.NewSession => v.newSession(c.host, c.name),
		AppCommandKind.SelectSession => v.selectSession(c.session),
		AppCommandKind.RenameSession => v.renameSession(c.session, c.name),
		AppCommandKind.SyncSession => v.syncSession(c.session),
		AppCommandKind.ToggleLayoutNode => v.toggleLayoutNode(c.id),
		AppCommandKind.ShowLayoutNode => v.showLayoutNode(c.id, c.shown),
		AppCommandKind.SelectLayoutChild => v.showStackChild(c.stack, c.child),
		AppCommandKind.ResizeLayoutNode => v.setLayoutSize(c.id, c.px, c.weight),
		AppCommandKind.NewTab => v.newTabOn(c.host ?? v.shownHost().id),
		AppCommandKind.CloseTab => v.askCloseTab(null),
		AppCommandKind.CloseTabAt => v.askCloseTab(c.tab),
		AppCommandKind.SelectTab => v.selectTab(c.tab),
		AppCommandKind.GotoTab => v.gotoTab(c.index),
		AppCommandKind.CycleTab => v.cycleTab(c.by),
		AppCommandKind.MoveTab => v.send({ kind: CommandKind.MoveTab, by: c.by }),
		AppCommandKind.RenameTab => v.renameActiveTab(),
		AppCommandKind.BeginTabRename => v.beginTabRename(c.tab),
		AppCommandKind.SetTabTitle => v.setTabTitle(c.tab, c.title),
		AppCommandKind.CancelTabRename => v.cancelTabRename(),
		AppCommandKind.ToggleSidebar => v.toggleSidebar(),
		AppCommandKind.ResizeSidebar => v.resizeSidebar(c.cols),
		AppCommandKind.PickHost => v.askHost(),
		AppCommandKind.AddHost => v.askNewHost(),
		AppCommandKind.RemoveHost => v.askRemoveHost(),
		AppCommandKind.ChooseHost => v.chooseHost(c.host),
		AppCommandKind.SubmitHost => v.submitHost(c.label, c.address),
		AppCommandKind.DismissHostDialog => v.shutHostDialog(),
		AppCommandKind.StepHostChoice => v.hostDialog.step(c.by),
		AppCommandKind.EditHostLabel => v.hostDialog.editLabel(c.label),
		AppCommandKind.EditHostAddress => v.hostDialog.editAddress(c.address),
		AppCommandKind.ConfirmClose => {
			if (v.confirm.visible()) { v.confirmed(); }
		},
		AppCommandKind.CancelClose => v.cancelled(),
		AppCommandKind.FindAgent => v.toggleAgentFinder(),
		AppCommandKind.FocusNextDoneAgent => v.focusNextDoneAgent(),
		AppCommandKind.FilterAgents => v.filterAgents(c.filter),
		AppCommandKind.StepAgent => v.stepAgent(c.by),
		AppCommandKind.ChooseAgent => v.chooseAgent(c.pane),
		AppCommandKind.DismissAgentFinder => v.dismissAgentFinder(),
		AppCommandKind.ViewCommand => v.runViewCommand(c.view, c.command),
	};
}

export function viewCommand(this v: WorkspaceView, named: string): void {
	const c = viewCommandNamed(named);
	if (!c.ok || c.value === null) {
		v.host.report.note(
			`internal: a view keybind gave ${named}, which names no view command`,
		);
		return;
	}
	v.run(c.value);
}

export function windowAction(this v: WorkspaceView, action: Action): void {
	const c = commandOf(action);
	if (c === null) {
		v.host.report.note(`the window does not run ${action.toString()}`);
		return;
	}
	v.run(c);
}
