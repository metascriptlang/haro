import { TermError } from "../../controller/term";
import { PaneId } from "../../workspace/tree";
import {
	CommandKind,
	EventKind,
	WorkspaceEvent,
} from "../../workspace/workspace";
import { RunningPane, apply as applyEvent } from "../panes";
import { notify } from "../components/features/terminal/paneModel";
import { LinkState, LinkedHost, displayName, markSides } from "./linkedHost";
import { forgetPane } from "./paneHooks";
import { learnMetadata } from "./paneMetadata";
import { quit } from "./quit";
import { redraw, refitPanes } from "./redraw";
import { showHosts } from "./sidebarHosts";
import { WorkspaceView, focusedModel, isPendingShow, show } from "./view";

export function shellFailed(this v: WorkspaceView, why: string): void {
	v.focusedModel()?.notify(
		`The shell did not start (${why}): check command in config.ms, or --shell`,
	);
}

function paneNotStarted(
	this v: WorkspaceView,
	h: LinkedHost,
	id: PaneId,
	error: TermError,
): void {
	const why = error.toString();
	if (!h.inProcess) {
		const pane = id as int32;
		v.host.report.note(`pane ${pane}: the window could not show it: ${why}`);
		v.focusedModel()?.notify(`Pane ${pane} could not be shown (${why})`);
		return;
	}
	if (h.panes.running.length == 0) {
		v.host.report.fail(`open: ${why}`);
		return;
	}
	v.shellFailed(why);
	h.queue.push({ kind: CommandKind.ClosePane, pane: id });
}

function letServerGo(h: LinkedHost): void {
	h.link?.detach();
	h.link = null;
	h.inbox = [];
	h.state = LinkState.Offline;
	h.reason = "no shells";
}

async function emptied(this v: WorkspaceView, h: LinkedHost): Promise<boolean> {
	if (v.hosts.some((other: LinkedHost): boolean => other.w.tabs.length > 0)) {
		v.host.report.note(`the last pane on ${h.displayName()} closed`);
		if (!h.inProcess) { letServerGo(h); }
		v.showHosts();
		return false;
	}
	v.host.report.note("the last pane closed");
	await v.quit();
	return true;
}

function paneOpened(
	this v: WorkspaceView,
	h: LinkedHost,
	id: PaneId,
	refusal: TermError | null,
): void {
	if (refusal !== null) {
		v.paneNotStarted(h, id, refusal);
	} else {
		const _metadata = v.learnMetadata({ host: h.id, pane: id });
	}
}

export function showPending(this v: WorkspaceView, h: LinkedHost): void {
	if (!v.isPendingShow(h) || h.w.tabs.length == 0) { return; }
	v.pendingShow = null;
	v.show(h.id);
}

function reportFirstPane(this v: WorkspaceView, h: LinkedHost): void {
	if (h.panes.running.length == 0) { return; }
	const started = v.started;
	v.started = (later: RunningPane): void => {};
	started(h.panes.running[0]);
}

export async function applyEvents(
	this v: WorkspaceView,
	h: LinkedHost,
	events: WorkspaceEvent[],
): Promise<void> {
	const firstStart = h.panes.running.length == 0 && v.hooks.length == 0;
	for (const e of events) {
		if (e.kind == EventKind.WorkspaceEmpty) {
			if (await v.emptied(h)) { return; }
			continue;
		}
		if (e.kind == EventKind.PaneClosed) {
			v.forgetPane({ host: h.id, pane: e.pane });
		}
		const refusal = await h.panes.applyEvent(e);
		if (e.kind == EventKind.PaneOpened) { v.paneOpened(h, e.pane, refusal); }
	}
	if (v.area.refitAll) { v.refitPanes(); }
	h.markSides();
	v.showPending(h);
	v.redraw();
	if (firstStart) { v.reportFirstPane(h); }
}
