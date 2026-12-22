import { flush } from "../../../../neon/src/core/runtime";
import { Pane, PaneId, panes } from "../../workspace/tree";
import { HostPane, HostTab } from "../../workspace/hosted";
import { CommandKind, activeTab, tabWith } from "../../workspace/workspace";
import { foregroundIsShell, paneOf } from "../panes";
import {
	CloseAsk,
	Closing,
	ask,
	closeNeedsConfirm,
	dismiss,
} from "../components/features/confirm/confirmModel";
import { LinkedHost, runningIds } from "./linkedHost";
import { learnMetadata } from "./paneMetadata";
import { quit } from "./quit";
import { giveKeyboardToPane } from "./redraw";
import { sendTo } from "./send";
import {
	HostCommand,
	WorkspaceView,
	focusedAt,
	hostOf,
	primary,
	shownHost,
} from "./view";

async function busyCount(h: LinkedHost, ids: PaneId[]): Promise<int32> {
	let busy: int32 = 0;
	const link = h.link;
	for (const id of ids) {
		const pane = h.panes.paneOf(id);
		if (pane === null) { continue; }
		const running =
			h.inProcess || link === null
				? !(await pane.foregroundIsShell())
				: await link.busy(id);
		if (running) { busy += 1; }
	}
	return busy;
}

function closeNow(this v: WorkspaceView, then: HostCommand | null): void {
	if (then === null) {
		const _quit = v.quit();
		return;
	}
	const h = v.hostOf(then.host);
	if (h !== null) { v.sendTo(h, then.command); }
}

async function askClose(
	this v: WorkspaceView,
	what: Closing,
	h: LinkedHost,
	ids: PaneId[],
	then: HostCommand | null,
): Promise<void> {
	if (v.confirm.visible()) { return; }
	const confirming = v.config().confirmClose;
	const busy = confirming ? await busyCount(h, ids) : 0;
	if (!closeNeedsConfirm(busy == 0, confirming)) {
		v.closeNow(then);
		return;
	}
	v.closing = then;
	const asked: CloseAsk = { what, program: "", count: ids.length as int32 };
	v.confirm.ask(asked, v.font.metrics.cellWidth(), v.area.width);
	flush();
}

export function confirmed(this v: WorkspaceView): void {
	v.confirm.dismiss();
	const then = v.closing;
	v.closing = null;
	v.closeNow(then);
}

export function cancelled(this v: WorkspaceView): void {
	v.confirm.dismiss();
	v.closing = null;
	flush();
	v.giveKeyboardToPane();
}

export function askClosePane(this v: WorkspaceView, at: HostPane | null): void {
	const id = at ?? v.focusedAt();
	const h = id === null ? null : v.hostOf(id.host);
	if (id === null || h === null) { return; }
	const close: HostCommand = {
		host: h.id,
		command: { kind: CommandKind.ClosePane, pane: id.pane },
	};
	const _asked = v.askClose(Closing.Pane, h, [id.pane], close);
}

export function askCloseTab(this v: WorkspaceView, at: HostTab | null): void {
	const h = at === null ? v.shownHost() : v.hostOf(at.host);
	if (h === null) { return; }
	const tab = at === null ? h.w.activeTab() : h.w.tabWith(at.tab);
	if (tab === null) { return; }
	const ids = tab.root.panes().map((p: Pane): PaneId => p.id);
	const close: HostCommand = {
		host: h.id,
		command: { kind: CommandKind.CloseTab, tab: tab.id },
	};
	const _asked = v.askClose(Closing.Tab, h, ids, close);
}

export function closeWindow(this v: WorkspaceView): void {
	v.host.report.note("Close Window, Quit or a keybind asked to close");
	if (v.hosts.some((h: LinkedHost): boolean => !h.inProcess)) {
		const _detached = v.quit();
		return;
	}
	const h = v.primary();
	const _asked = v.askClose(Closing.Window, h, h.runningIds(), null);
}

export function shellExited(
	this v: WorkspaceView,
	id: HostPane,
	code: int32,
): void {
	const pane = id.pane as int32;
	v.host.report.note(`pane ${pane}: the shell exited with code ${code}`);
	const h = v.hostOf(id.host);
	if (h === null || !h.inProcess) { return; }
	const _metadata = v.learnMetadata(id);
	if (v.launch.recording !== null) { return; }
	v.sendTo(h, { kind: CommandKind.ClosePane, pane: id.pane });
}
