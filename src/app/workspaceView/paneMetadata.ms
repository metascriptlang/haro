import { Shell } from "../../controller/shell";
import {
	ContextWatch,
	create,
	looked,
	refresh,
} from "../../controller/context";
import { Pane, PaneId, panes } from "../../workspace/tree";
import { HostPane } from "../../workspace/hosted";
import { PaneContext } from "../../workspace/paneContext";
import { Alert, alertsOf, visibleText } from "../../workspace/attention";
import { Tab, sessionWith } from "../../workspace/workspace";
import { MessageKind, countsSeenTurns } from "../../server/protocol";
import { appLabel, sessionLabel } from "../navigation";
import {
	LinkedHost,
	contextOf,
	displayName,
	markSides,
	takeContext,
	watchOf,
} from "./linkedHost";
import { redraw } from "./redraw";
import { sidebarHosts } from "./sidebarHosts";
import { WorkspaceView, hostOf, paneAt } from "./view";

function placeOf(this v: WorkspaceView, h: LinkedHost, pane: PaneId): string {
	const tab = h.w.tabs.find((t: Tab): boolean =>
		t.root.panes().some((p: Pane): boolean => p.id == pane),
	);
	const session = tab === null ? null : h.w.sessionWith(tab.session);
	const label =
		session === null
			? `pane ${pane as int32}`
			: sessionLabel(session, h.w.tabs, h.contexts);
	return v.hosts.length > 1 ? `${h.displayName()} · ${label}` : label;
}

export function alertAgents(
	this v: WorkspaceView,
	h: LinkedHost,
	before: PaneContext[],
): void {
	const c = v.config();
	if (v.chime.rings(h.id, before, h.contexts, performance.now(), c.agentSound)) {
		v.host.ring(c.agentSoundFile);
	}
	const at = v.lookingAt;
	const lookingAt = at !== null && at.host == h.id ? at.pane : null;
	for (const a of alertsOf(before, h.contexts, lookingAt)) {
		const name = visibleText(appLabel(a.app == "" ? "agent" : a.app));
		const message = visibleText(a.message);
		const where = v.placeOf(h, a.pane);
		const body = message == "" ? where : `${where}: ${message}`;
		match (a.alert) {
			Alert.None => {},
			Alert.NeedsYou => {
				v.app.notify(`${name} needs you`, body, true);
				v.host.attention();
			},
			Alert.Finished => {
				v.app.notify(`${name} finished`, body, true);
			},
		};
	}
}

function markWatchLooked(
	this v: WorkspaceView,
	h: LinkedHost,
	context: PaneContext,
): void {
	const watch = h.watchOf(context.pane);
	if (watch === null || !watch.looked(context.turns)) { return; }
	h.takeContext(watch.value);
	v.setTabs(v.sidebarHosts());
}

export function markLooked(this v: WorkspaceView): void {
	const at = v.lookingAt;
	if (at === null) { return; }
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	const context = h.contextOf(at.pane);
	if (context === null || context.turns <= context.seen) { return; }
	if (h.inProcess) {
		v.markWatchLooked(h, context);
		return;
	}
	const link = h.link;
	if (link !== null && countsSeenTurns(link.version)) {
		link.send({
			kind: MessageKind.Looked,
			pane: at.pane,
			turns: context.turns,
		});
	}
}

export function looking(
	this v: WorkspaceView,
	id: HostPane,
	on: boolean,
): void {
	const at = v.lookingAt;
	if (on) {
		v.lookingAt = id;
	} else if (at !== null && at == id) {
		v.lookingAt = null;
	}
	v.markLooked();
}

function watched(h: LinkedHost, pane: PaneId): ContextWatch {
	const known = h.watchOf(pane);
	if (known !== null) { return known; }
	const watch = ContextWatch.create(pane);
	h.watches.push(watch);
	return watch;
}

async function refreshed(shell: Shell, watch: ContextWatch): Promise<boolean> {
	try {
		return await refresh(shell, watch);
	} catch (error) {
		watch.value = { ...watch.value, error: `metadata: ${error}` };
		return true;
	}
}

export async function learnMetadata(
	this v: WorkspaceView,
	id: HostPane,
): Promise<void> {
	const h = v.hostOf(id.host);
	const pane = v.paneAt(id);
	if (h === null || !h.inProcess || pane === null) { return; }
	const watch = watched(h, id.pane);
	const changed = await refreshed(pane.shell, watch);
	if (!changed || v.paneAt(id) !== pane) { return; }
	const before = h.contexts;
	h.takeContext(watch.value);
	h.markSides();
	v.alertAgents(h, before);
	v.setTabs(v.sidebarHosts());
	v.redraw();
	v.markLooked();
}
