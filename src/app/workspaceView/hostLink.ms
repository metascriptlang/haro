import { flush } from "../../../../neon/src/core/runtime";
import { vtBuild } from "../../vt/snapshot";
import { predicts } from "../../controller/predict";
import { PaneId } from "../../workspace/tree";
import {
	CommandKind,
	EventKind,
	WorkspaceEvent,
	focusedPane,
} from "../../workspace/workspace";
import { Message } from "../../server/protocol";
import {
	Attached,
	DialError,
	Failure,
	ServerLink,
	linkTo,
} from "../../client/link";
import { Screen } from "../../client/wire";
import { RemotePanes } from "../panes";
import { notify } from "../components/features/terminal/paneModel";
import { applyEvents } from "./events";
import { dropHeldInput, holdInput, resumeInput } from "./heldInput";
import { drainInbox } from "./inbox";
import {
	LinkState,
	LinkedHost,
	adopt,
	cancelRetry,
	displayName,
	latencyText,
	placedPanes,
} from "./linkedHost";
import { emptyFrame } from "./look";
import { forgetPanesOf } from "./paneHooks";
import { closeHostShells } from "./quit";
import { sendTo } from "./send";
import { showHosts, sidebarHosts } from "./sidebarHosts";
import {
	WorkspaceView,
	focusedModel,
	isPendingShow,
	isShown,
	primary,
} from "./view";

const ATTACH_TIMEOUT_MS: int32 = 5000;
const FIRST_RETRY_MS: int32 = 1000;
const LAST_RETRY_MS: int32 = 30000;

function retryDelayMs(failures: int32): int32 {
	let delay = FIRST_RETRY_MS;
	for (let i: int32 = 0; i < failures && delay < LAST_RETRY_MS; i++) {
		delay *= 2;
	}
	return Math.min(delay, LAST_RETRY_MS);
}

function openingEvents(h: LinkedHost): WorkspaceEvent[] {
	const events: WorkspaceEvent[] = [];
	for (const tab of h.w.tabs) {
		for (const p of h.placedPanes(tab)) {
			events.push({
				kind: EventKind.PaneOpened,
				pane: p.pane.id,
				tab: tab.id,
				origin: p.pane.origin,
				rect: p.rect,
			});
		}
	}
	const focused = h.w.focusedPane();
	if (focused !== null) {
		events.push({ kind: EventKind.FocusChanged, pane: focused });
	}
	return events;
}

export async function dropPanes(
	this v: WorkspaceView,
	h: LinkedHost,
): Promise<void> {
	h.inbox = [];
	await closeHostShells(h);
	h.panes.running = [];
	v.forgetPanesOf(h.id);
	h.contexts = [];
	h.watches = [];
	h.w.sessions = [];
	h.w.tabs = [];
	h.w.active = null;
	if (v.isShown(h)) { v.setLayout(emptyFrame(h.w.dividerCells)); }
	v.setTabs(v.sidebarHosts());
	flush();
}

function remotePanes(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
	screens: Screen[],
): RemotePanes {
	return {
		screens,
		input: (pane: PaneId, bytes: Vec<uint8>): void => {
			if (h.paused) {
				v.holdInput(h, pane, bytes);
			} else {
				link.input(pane, bytes);
			}
		},
	};
}

function listenTo(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
): void {
	h.rttMs = null;
	h.predicting = false;
	if (h.dial !== null) {
		link.measure((ms: float64): void => {
			v.measured(h, link, ms);
		});
	}
	link.listen(
		(ms: Message[]): void => {
			v.received(h, link, ms);
		},
		(why: string): void => {
			v.lost(h, link, why);
		},
	);
}

export async function attachHost(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
	attached: Attached,
): Promise<void> {
	if (h.panes.running.length > 0 || h.w.tabs.length > 0) {
		await v.dropPanes(h);
	}
	h.link = link;
	h.state = LinkState.Connected;
	h.reason = "";
	h.failures = 0;
	h.panes.remote = v.remotePanes(h, link, attached.screens);
	h.adopt(attached.layout);
	await v.applyEvents(h, openingEvents(h));
	if (h.w.tabs.length == 0) {
		if (h === v.primary()) { link.command({ kind: CommandKind.NewTab }); }
		v.showHosts();
	}
	link.fit(v.area.cols, v.area.rows);
	v.listenTo(h, link);
	resumeInput(h, link);
}

export async function attachTo(
	this v: WorkspaceView,
	link: ServerLink,
	attached: Attached,
): Promise<void> {
	await v.attachHost(v.primary(), link, attached);
}

export async function detachPanes(this v: WorkspaceView): Promise<void> {
	const h = v.primary();
	h.link?.detach();
	h.link = null;
	h.state = LinkState.Offline;
	h.reason = "detached";
	await v.dropPanes(h);
}

function measured(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
	ms: float64,
): void {
	if (h.link !== link) { return; }
	const was = h.latencyText();
	h.rttMs = ms;
	h.predicting = predicts(v.config().remotePrediction, ms, h.predicting);
	for (const pane of h.panes.running) { pane.shell.predict(h.predicting, ms); }
	if (h.latencyText() != was) { v.showHosts(); }
}

export async function dialHost(
	this v: WorkspaceView,
	h: LinkedHost,
): Promise<void> {
	const dial = h.dial;
	if (dial === null || h.dialing || h.link !== null || v.quitting) { return; }
	h.dialing = true;
	h.state = LinkState.Connecting;
	v.showHosts();
	const uploading = (): void => {
		h.state = LinkState.Uploading;
		v.showHosts();
	};
	const got = await linkTo(
		dial,
		uploading,
		vtBuild(),
		v.area.cols,
		v.area.rows,
		ATTACH_TIMEOUT_MS,
	);
	h.dialing = false;
	if (v.quitting || h.dial === null || !v.hosts.includes(h)) {
		if (got.ok) { got.value.link.detach(); }
		return;
	}
	if (got.ok) {
		v.host.report.note(`${h.displayName()}: attached`);
		await v.attachHost(h, got.value.link, got.value.attached);
		return;
	}
	await v.dialFailed(h, got.error);
}

async function dialFailed(
	this v: WorkspaceView,
	h: LinkedHost,
	e: DialError,
): Promise<void> {
	match (e.failure) {
		Failure.Offline => v.offline(h, e.why),
		Failure.Refused => v.dialRefused(h, e.why),
		Failure.Unkept => {
			await v.unkept(h, e);
		},
	};
}

function dialRefused(this v: WorkspaceView, h: LinkedHost, why: string): void {
	v.dropHeldInput(h);
	v.host.report.note(`${h.displayName()}: refused: ${why}`);
	h.state = LinkState.Refused;
	h.reason = why;
	v.showHosts();
}

async function unkept(
	this v: WorkspaceView,
	h: LinkedHost,
	e: DialError,
): Promise<void> {
	v.dropHeldInput(h);
	v.host.report.note(`${h.displayName()}: no session keeping: ${e.why}`);
	await v.dropPanes(h);
	h.inProcess = true;
	h.state = LinkState.Unkept;
	h.reason = e.why;
	h.panes.remote = null;
	h.panes.launch = {
		...v.launch,
		command: e.command,
		shellScripts: null,
		startIn: null,
	};
	v.showHosts();
	if (h === v.primary() || v.isPendingShow(h)) {
		v.sendTo(h, { kind: CommandKind.NewTab });
	}
}

function offline(this v: WorkspaceView, h: LinkedHost, why: string): void {
	h.state = LinkState.Offline;
	h.reason = why;
	v.showHosts();
	if (h.dial === null || v.quitting) { return; }
	const delay = retryDelayMs(h.failures);
	h.failures += 1;
	v.host.report.note(
		`${h.displayName()}: offline (${why}); trying again in ${delay} ms`,
	);
	h.retry = setTimeout((): void => {
		h.retry = null;
		const _dialed = v.dialHost(h);
	}, delay);
}

export function retryNow(this v: WorkspaceView, h: LinkedHost): void {
	h.cancelRetry();
	const _dialed = v.dialHost(h);
}

function lost(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
	why: string,
): void {
	if (h.link !== link) { return; }
	if (h.receiving) {
		h.lostWhy = why;
		return;
	}
	h.link = null;
	link.detach();
	h.inbox = [];
	v.host.report.note(`server ${h.displayName()}: ${why}`);
	if (h.dial === null) {
		v.focusedModel()?.notify(
			`Haro lost its server: ${why}. ` +
				"Close this window and open Haro again.",
		);
	}
	v.offline(h, why);
}

function received(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
	ms: Message[],
): void {
	if (h.link !== link) { return; }
	for (const m of ms) { h.inbox.push(m); }
	if (h.receiving) { return; }
	const _taken = v.takeInbox(h, link);
}

async function takeInbox(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
): Promise<void> {
	const why = await v.drainInbox(h);
	if (why !== null) { v.lost(h, link, why); }
}

test "a dropped host waits 1, 2, 4 seconds and so on before it dials again, never more than 30" {
	assert retryDelayMs(0) == 1000;
	assert retryDelayMs(1) == 2000;
	assert retryDelayMs(2) == 4000;
	assert retryDelayMs(4) == 16000;
	assert retryDelayMs(5) == 30000;
	assert retryDelayMs(40) == 30000;
}
