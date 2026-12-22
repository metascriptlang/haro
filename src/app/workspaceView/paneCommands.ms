import { flush } from "../../../../neon/src/core/runtime";
import { Action } from "../../input/bindings";
import { SelectRequest } from "../../select/select";
import { Axis, PaneId } from "../../workspace/tree";
import { HostId, HostPane } from "../../workspace/hosted";
import { CommandKind, Direction } from "../../workspace/workspace";
import { splitsBefore, swapsPanes } from "../../server/protocol";
import {
	perform,
	select,
	typeText,
} from "../components/features/terminal/paneActions";
import { PaneModel, notify } from "../components/features/terminal/paneModel";
import { dismiss } from "../components/features/workspace/paneMenuModel";
import { displayName } from "./linkedHost";
import { giveKeyboardToPane, showHost } from "./redraw";
import { send, sendTo } from "./send";
import {
	WorkspaceView,
	focusedAt,
	focusedModel,
	hostOf,
	paneAt,
	shownHost,
} from "./view";

export function focusPane(this v: WorkspaceView, id: HostPane): void {
	const h = v.hostOf(id.host);
	if (h === null) { return; }
	v.showHost(h);
	v.sendTo(h, { kind: CommandKind.FocusPane, pane: id.pane });
}

export function split(
	this v: WorkspaceView,
	axis: Axis,
	before: boolean,
	at: HostPane | null,
): void {
	const target = at ?? v.focusedAt();
	const h = target === null ? null : v.hostOf(target.host);
	if (target === null || h === null) { return; }
	const link = h.link;
	if (before && link !== null && !splitsBefore(link.version)) {
		v.focusedModel()?.notify(
			`No split left or up: ${h.displayName()} runs an older ` +
				`Haro server (protocol ${link.version}). ` +
				"It is replaced once its shells are closed.",
		);
		return;
	}
	v.sendTo(h, { kind: CommandKind.Split, pane: target.pane, axis, before });
}

export function swapPane(
	this v: WorkspaceView,
	at: HostPane,
	active: PaneId,
): void {
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	const link = h.link;
	if (link !== null && !swapsPanes(link.version)) {
		v.focusedModel()?.notify(
			"Swap requires a newer Haro server " +
				`(current protocol ${link.version}).`,
		);
		return;
	}
	v.sendTo(h, { kind: CommandKind.SwapPanes, pane: at.pane, active });
}

export function resizePane(this v: WorkspaceView, direction: Direction): void {
	const cells = v.config().paneResizeStep as int32;
	v.send({ kind: CommandKind.Resize, direction, cells });
}

export function zoomPane(this v: WorkspaceView, at: HostPane | null): void {
	const h = at === null ? v.shownHost() : v.hostOf(at.host);
	if (h === null) { return; }
	if (at !== null) { v.focusPane(at); }
	v.sendTo(h, { kind: CommandKind.ToggleZoom });
}

export function moveDivider(
	this v: WorkspaceView,
	host: HostId,
	pane: PaneId,
	axis: Axis,
	by: int32,
): void {
	const h = v.hostOf(host);
	if (h === null) { return; }
	v.sendTo(h, { kind: CommandKind.MoveDivider, pane, axis, by });
}

export function dismissPaneMenu(this v: WorkspaceView): void {
	v.paneMenu.dismiss();
	flush();
	v.giveKeyboardToPane();
}

function modelNamed(
	this v: WorkspaceView,
	at: HostPane,
	command: string,
): PaneModel | null {
	const p = v.paneAt(at);
	if (p !== null) { return p.model; }
	const pane = at.pane as int32;
	const host = at.host as int32;
	v.host.report.note(`${command}: no pane ${pane} on host ${host}`);
	return null;
}

export function performIn(
	this v: WorkspaceView,
	at: HostPane | null,
	action: Action,
): void {
	const target = at ?? v.focusedAt();
	if (target === null) {
		v.host.report.note(`${action.toString()}: no pane has the focus`);
		return;
	}
	v.modelNamed(target, action.toString())?.perform(action);
}

export function selectIn(
	this v: WorkspaceView,
	at: HostPane,
	command: string,
	request: SelectRequest,
): void {
	v.modelNamed(at, command)?.select(request);
}

export function sendText(
	this v: WorkspaceView,
	at: HostPane,
	text: string,
): void {
	v.modelNamed(at, "send_text")?.typeText(text);
}
