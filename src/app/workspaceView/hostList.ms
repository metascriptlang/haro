import { RemoteHost, dividerCellsOf } from "../../config/config";
import { PaneId } from "../../workspace/tree";
import { HostId } from "../../workspace/hosted";
import { Workspace, create } from "../../workspace/workspace";
import { Dial } from "../../client/link";
import { destinationOf } from "../../client/destination";
import { readKept, writeKept } from "../../client/hostBook";
import { PaneHost, Panes, open } from "../panes";
import {
	Desktop,
	HostEvents,
	notify,
} from "../components/features/terminal/paneModel";
import { dialHost, dropPanes } from "./hostLink";
import { LinkState, LinkedHost, cancelRetry, displayName } from "./linkedHost";
import { eventsFor } from "./paneHooks";
import { redraw } from "./redraw";
import { showHosts } from "./sidebarHosts";
import {
	WorkspaceView,
	focusedModel,
	hostOf,
	isPendingShow,
	primary,
} from "./view";

function panesFor(this v: WorkspaceView, id: HostId): Panes {
	const h = v.host;
	const paneHost: PaneHost = {
		desktopFor: (pane: PaneId): Desktop => v.desktopFor(v, { host: id, pane }),
		eventsFor: (pane: PaneId): HostEvents => v.eventsFor({ host: id, pane }),
		report: h.report,
		timing: h.timing,
		keyHook: h.keyHook,
		shellHook: h.shellHook,
		metrics: v.font.metrics,
		started: v.config(),
		stats: h.stats,
	};
	const panes = Panes.open(v.launch, paneHost, 0, 0);
	if (v.hosts.length > 0) {
		panes.cellWidth = v.hosts[0].panes.cellWidth;
		panes.cellHeight = v.hosts[0].panes.cellHeight;
	}
	return panes;
}

export function pushHost(
	this v: WorkspaceView,
	label: string,
	dial: Dial | null,
	inProcess: boolean,
): LinkedHost {
	const id = v.issuedHosts as HostId;
	v.issuedHosts += 1;
	const created = Workspace.create(dividerCellsOf(v.config()));
	if (!created.ok) {
		throw new Error(`workspace: ${created.error.toString()}`);
	}
	const h: LinkedHost = {
		id,
		label,
		dial,
		inProcess,
		link: null,
		w: created.value,
		contexts: [],
		watches: [],
		panes: v.panesFor(id),
		state: inProcess ? LinkState.InProcess : LinkState.Connecting,
		reason: "",
		failures: 0,
		retry: null,
		dialing: false,
		queue: [],
		draining: false,
		inbox: [],
		receiving: false,
		lostWhy: null,
		rttMs: null,
		predicting: false,
		paused: false,
		held: [],
		heldBytes: 0,
	};
	v.hosts.push(h);
	return h;
}

export function addRemote(
	this v: WorkspaceView,
	label: string,
	dial: Dial,
): LinkedHost {
	const h = v.pushHost(label, dial, false);
	v.showHosts();
	if (v.begun) {
		const _dialed = v.dialHost(h);
	}
	return h;
}

function keepHosts(this v: WorkspaceView): Result<void, string> {
	const saved = writeKept(v.host.hostBook.path, v.kept);
	if (!saved.ok) { v.host.report.note(`remote hosts: ${saved.error}`); }
	return saved;
}

export function addHost(
	this v: WorkspaceView,
	label: string,
	address: string,
): Result<void, string> {
	const name = label.trim();
	if (name == "") { return Result.err("A host needs a label."); }
	if (v.hosts.some((h: LinkedHost): boolean => h.displayName() == name)) {
		return Result.err(`The label ${name} is taken.`);
	}
	const destination = destinationOf(address.trim());
	if (!destination.ok) {
		return Result.err(`The address ${destination.error}.`);
	}
	const _added = v.addRemote(name, v.host.hostBook.dial(destination.value));
	v.kept.push({ label: name, address: destination.value });
	const saved = v.keepHosts();
	v.focusedModel()?.notify(
		saved.ok
			? `${name} is added and comes back the next time Haro opens.`
			: `${name} is added to this window, ` +
					`but Haro could not keep it: ${saved.error}`,
	);
	return Result.ok(null);
}

export function addHosts(
	this v: WorkspaceView,
	configured: Vec<RemoteHost>,
): void {
	const book = v.host.hostBook;
	for (const c of configured) {
		const _added = v.addRemote(c.label, book.dial(c.address));
	}
	const kept = readKept(book.path);
	if (!kept.ok) {
		v.host.report.note(`remote hosts: ${kept.error}`);
		return;
	}
	for (const k of kept.value) {
		if (configured.some((c: RemoteHost): boolean => c.label == k.label)) {
			continue;
		}
		v.kept.push(k);
		const _added = v.addRemote(k.label, book.dial(k.address));
	}
}

export async function removeHost(
	this v: WorkspaceView,
	id: HostId,
): Promise<void> {
	const h = v.hostOf(id);
	if (h === null || h === v.primary()) { return; }
	v.kept = v.kept.filter((k: RemoteHost): boolean => k.label != h.label);
	const _saved = v.keepHosts();
	h.cancelRetry();
	h.dial = null;
	h.link?.detach();
	h.link = null;
	await v.dropPanes(h);
	v.hosts = v.hosts.filter((k: LinkedHost): boolean => !(k.id == id));
	if (v.isPendingShow(h)) { v.pendingShow = null; }
	v.redraw();
}
