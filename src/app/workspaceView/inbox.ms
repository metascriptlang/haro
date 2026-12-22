import { PaneId } from "../../workspace/tree";
import { Message, MessageKind } from "../../server/protocol";
import { Feed, add } from "../../client/feeds";
import { Layout, Screen, screenParts } from "../../client/wire";
import { paneOf } from "../panes";
import { shellExited } from "./closing";
import { applyEvents, shellFailed, showPending } from "./events";
import { LinkedHost, adopt, displayName, markSides } from "./linkedHost";
import { wakePanes } from "./paneHooks";
import { alertAgents, markLooked } from "./paneMetadata";
import { redraw } from "./redraw";
import { WorkspaceView } from "./view";

function feed(this v: WorkspaceView, h: LinkedHost, feeds: Feed[]): void {
	if (feeds.length == 0) { return; }
	const fed: PaneId[] = [];
	for (const f of feeds) {
		const pane = h.panes.paneOf(f.pane);
		if (pane === null) {
			v.host.report.note(
				`server ${h.displayName()}: output for pane ` +
					`${f.pane as int32}, which this window does not show`,
			);
			continue;
		}
		pane.shell.feed(f.first, f.last, [...f.bytes]);
		if (!fed.includes(f.pane)) { fed.push(f.pane); }
	}
	feeds.length = 0;
	v.wakePanes(h, fed);
}

function takeLayout(this v: WorkspaceView, h: LinkedHost, l: Layout): void {
	const before = h.contexts;
	h.adopt(l);
	h.markSides();
	v.alertAgents(h, before);
	v.markLooked();
}

function takeScreens(
	this v: WorkspaceView,
	h: LinkedHost,
	screens: Screen[],
): void {
	const remote = h.panes.remote;
	const reseeded: PaneId[] = [];
	for (const s of screens) {
		const pane = h.panes.paneOf(s.pane);
		if (pane !== null) {
			pane.shell.reseed(s.seed);
			reseeded.push(s.pane);
		} else if (remote !== null) {
			remote.screens.push(s);
		}
	}
	v.wakePanes(h, reseeded);
}

function endLinkAfterDrain(h: LinkedHost, why: string): void {
	if (h.link !== null) { h.lostWhy = why; }
}

async function receive(
	this v: WorkspaceView,
	h: LinkedHost,
	m: Message,
): Promise<void> {
	const parts = screenParts(m);
	if (parts !== null) {
		const layout = parts.layout;
		if (layout !== null) { v.takeLayout(h, layout); }
		v.takeScreens(h, parts.screens);
		v.showPending(h);
		v.redraw();
		return;
	}
	match (m.kind) {
		MessageKind.Event => {
			await v.applyEvents(h, [m.event]);
		},
		MessageKind.Exited => {
			v.shellExited({ host: h.id, pane: m.pane }, m.code);
		},
		MessageKind.Unseen => {
			h.panes.paneOf(m.pane)?.shell.hideTyping(m.unseen);
		},
		MessageKind.Failed => {
			v.host.report.note(`pane ${m.pane as int32}: ${m.reason}`);
			v.shellFailed(m.reason);
		},
		MessageKind.Refused => {
			endLinkAfterDrain(h, `the server refused: ${m.reason}`);
		},
		MessageKind.Bye => {
			endLinkAfterDrain(h, "the server said goodbye");
		},
		MessageKind.Pause => {
			h.paused = true;
			h.link?.send({ kind: MessageKind.Paused });
		},
		_ => {
			const kind = m.kind.toString();
			v.host.report.note(`server: a window does not take ${kind}`);
		},
	};
}

async function takeBatch(
	this v: WorkspaceView,
	h: LinkedHost,
	batch: Message[],
): Promise<void> {
	const link = h.link;
	const feeds: Feed[] = [];
	for (const m of batch) {
		if (v.quitting || h.link !== link) { break; }
		if (m.kind == MessageKind.Output) {
			feeds.add(m.pane, m.seq, m.bytes);
		} else {
			v.feed(h, feeds);
			await v.receive(h, m);
		}
	}
	v.feed(h, feeds);
}

export async function drainInbox(
	this v: WorkspaceView,
	h: LinkedHost,
): Promise<string | null> {
	h.receiving = true;
	while (h.inbox.length > 0 && !v.quitting) {
		const batch = h.inbox;
		h.inbox = [];
		await v.takeBatch(h, batch);
	}
	h.receiving = false;
	const why = h.lostWhy;
	h.lostWhy = null;
	return why;
}
