import { Feed, add } from "../../src/client/feeds";
import { Attached, ServerLink, attach } from "../../src/client/link";
import { screenParts } from "../../src/client/wire";
import { fit, shutdown } from "../../src/controller/term";
import {
	predictTyped,
	pumpFrame,
} from "../../src/controller/termFrame";
import { overlayAt } from "../../src/controller/predict";
import { Seed, dropInbound, feed } from "../../src/pty/remote";
import { Message, MessageKind } from "../../src/server/protocol";
import { connectToUnix } from "../../src/server/transport";
import { reseeded } from "../../src/session/session";
import { vtBuild } from "../../src/vt/vt";
import { Axis, PaneId } from "../../src/workspace/tree";
import {
	CommandKind,
	EventKind,
	Tab,
} from "../../src/workspace/workspace";
import { Driver, SETUP_TIMEOUT_MS } from "./driver";
import {
	BenchPane,
	COLS,
	ROWS,
	drainOnce,
	rectOf,
	remotePane,
} from "./panes";
import { ServerProc, startServer, stopServer } from "./process";
import { arrived, settle, shownIn } from "./watch";

export const ATTACH_TIMEOUT_MS: int32 = 30000;

export class Client {
	readonly link: ServerLink;
	panes: BenchPane[] = [];
	tabs: Tab[] = [];
	opened: PaneId[] = [];
	reseeds: int32 = 0;
	batchAt: float64 = 0;
	busyMs: float64 = 0;
	longestMs: float64 = 0;
	failure: string = "";

	constructor(link: ServerLink) { this.link = link; }
}

function paneOf(this c: Client, id: PaneId): BenchPane | null {
	for (const p of c.panes) {
		if (p.id == id) { return p; }
	}
	return null;
}

function fed(this c: Client, feeds: Feed[]): void {
	for (const f of feeds) {
		const p = c.paneOf(f.pane);
		const remote = p?.remote ?? null;
		if (p === null || remote === null) { continue; }
		p.watch.arrived(c.batchAt, f);
		if (!remote.feed(f.first, f.last, move f.bytes)) {
			c.failure = `pane ${f.pane as int32} output out of order at ${f.first}`;
			return;
		}
		let more = true;
		while (more) {
			const drained = drainOnce(p);
			if (!drained.ok) {
				c.failure = drained.error;
				return;
			}
			more = drained.value;
		}
		if (p.predicting) {
			const planned = p.term.pumpFrame();
			if (!planned.ok) {
				const why = planned.error.toString();
				c.failure = `pane ${f.pane as int32} frame: ${why}`;
				return;
			}
		}
	}
	feeds.length = 0;
}

function reseed(this c: Client, p: BenchPane, seed: Seed): void {
	const remote = p.remote;
	if (remote === null) { return; }
	remote.dropInbound();
	c.reseeds += 1;
	const t = p.term;
	const s = t.session;
	if (s === null) {
		t.seed = seed;
		return;
	}
	const next = s.reseeded(seed, t.cols, t.rows, t.cellWidth, t.cellHeight);
	if (!next.ok) {
		c.failure = `pane ${p.id as int32} reseed: ${next.error.toString()}`;
		return;
	}
	t.session = next.value;
	const shown = p.watch.shownIn(next.value.vt, c.batchAt);
	if (!shown.ok) {
		c.failure = `pane ${p.id as int32} after reseed: ${shown.error}`;
	}
}

function laidOut(this c: Client, tabs: Tab[]): void {
	c.tabs = tabs;
	for (const p of c.panes) {
		const rect = rectOf(tabs, p.id);
		if (rect !== null) { const _fitted = p.term.fit(rect.cols, rect.rows); }
	}
}

function paneOpened(this c: Client, id: PaneId): void {
	const rect = rectOf(c.tabs, id);
	if (rect === null) {
		c.failure = `pane ${id as int32} opened outside the layout`;
		return;
	}
	const seed: Seed = {
		native: false,
		cols: rect.cols,
		rows: rect.rows,
		bytes: [],
	};
	const made = remotePane(id, seed, rect);
	if (!made.ok) {
		c.failure = made.error;
		return;
	}
	c.panes.push(made.value);
	c.opened.push(id);
}

function receivedOne(this c: Client, m: Message): void {
	const parts = screenParts(m);
	if (parts !== null) {
		const layout = parts.layout;
		if (layout !== null) { c.laidOut(layout.tabs); }
		for (const screen of parts.screens) {
			const p = c.paneOf(screen.pane);
			if (p !== null) { c.reseed(p, screen.seed); }
		}
	} else if (m.kind == MessageKind.Event) {
		const e = m.event;
		if (e.kind == EventKind.PaneOpened) { c.paneOpened(e.pane); }
	} else if (m.kind == MessageKind.Failed) {
		c.failure = `pane ${m.pane as int32} failed: ${m.reason}`;
	}
}

function received(this c: Client, ms: Message[]): void {
	const began = performance.now();
	c.batchAt = began;
	const feeds: Feed[] = [];
	for (const m of ms) {
		if (m.kind == MessageKind.Output) {
			feeds.add(m.pane, m.seq, m.bytes);
		} else {
			c.fed(feeds);
			c.receivedOne(m);
		}
	}
	c.fed(feeds);
	const took = performance.now() - began;
	c.busyMs += took;
	c.longestMs = Math.max(c.longestMs, took);
}

export async function linked(
	path: string,
): Promise<Result<ServerLink, string>> {
	const got = await connectToUnix(path, 2000);
	if (!got.ok) { return Result.err(`connect: ${got.error.toString()}`); }
	const link = new ServerLink(got.value);
	link.begin();
	return Result.ok(link);
}

export async function attachClient(
	s: ServerProc,
): Promise<Result<Client, string>> {
	const link = try await linked(s.path);
	const got = await attach(link, vtBuild(), COLS, ROWS, ATTACH_TIMEOUT_MS);
	if (!got.ok) { return Result.err(`attach: ${got.error.why}`); }
	return clientOf(link, got.value);
}

export function clientOf(
	link: ServerLink,
	attached: Attached,
): Result<Client, string> {
	const c = new Client(link);
	c.tabs = attached.layout.tabs;
	for (const screen of attached.screens) {
		const rect = rectOf(c.tabs, screen.pane);
		if (rect === null) {
			return Result.err(`screen for unknown pane ${screen.pane as int32}`);
		}
		c.panes.push(try remotePane(screen.pane, screen.seed, rect));
	}
	link.listen(
		(ms: Message[]): void => { c.received(ms); },
		(why: string): void => {
			if (c.failure == "") { c.failure = `link ended: ${why}`; }
		},
	);
	return Result.ok(c);
}

export function detachClient(c: Client): void {
	c.link.detach();
	for (const p of c.panes) { p.term.shutdown(); }
}

function predictedAhead(p: BenchPane, bytes: Vec<uint8>): void {
	p.term.predictTyped(bytes);
	const planned = p.term.pumpFrame();
	const ahead = p.term.decor.ahead;
	if (!planned.ok || ahead.guesses.length == 0) { return; }
	const last = ahead.guesses[ahead.guesses.length - 1];
	const over = ahead.overlayAt(last.y);
	if (over !== null && over.x + (over.text.length as int32) - 1 == last.x) {
		p.watch.found = true;
		p.watch.settle();
		p.predicted += 1;
	}
}

async function splitFirst(c: Client): Promise<Result<BenchPane, string>> {
	const before = c.opened.length;
	c.link.command({
		kind: CommandKind.Split,
		pane: c.panes[0].id,
		axis: Axis.SideBySide,
	});
	const deadline = performance.now() + SETUP_TIMEOUT_MS;
	while (c.opened.length == before) {
		if (c.failure != "") { return Result.err(c.failure); }
		if (performance.now() > deadline) {
			return Result.err("the split never opened");
		}
		await sleepAsync(1);
	}
	const p = c.paneOf(c.opened[c.opened.length - 1]);
	if (p === null) {
		return Result.err("the opened pane has no client term");
	}
	return Result.ok(p);
}

export function driverOf(
	c: Client,
	close: () => Promise<Result<float64, string>>,
): Driver {
	return {
		panes: c.panes,
		input: (p: BenchPane, bytes: Vec<uint8>): void => {
			p.sent += 1;
			c.link.input(p.id, bytes);
			if (p.predicting) { predictedAhead(p, bytes); }
		},
		poll: async (focus: BenchPane): Promise<Result<void, string>> => {
			if (c.failure != "") { return Result.err(c.failure); }
			await sleepAsync(1);
			return Result.ok(null);
		},
		split: async (): Promise<Result<BenchPane, string>> => {
			return await splitFirst(c);
		},
		close: close,
		reseeds: (): int32 => c.reseeds,
		busyMs: (): float64 => c.busyMs,
		takeLongestMs: (): float64 => {
			const longest = c.longestMs;
			c.longestMs = 0;
			return longest;
		},
	};
}

export async function clientDriver(): Promise<Result<Driver, string>> {
	const s = try await startServer();
	const attached = await attachClient(s);
	if (!attached.ok) {
		const _stopped = await stopServer(s);
		return Result.err(attached.error);
	}
	const c = attached.value;
	return Result.ok(driverOf(c, async (): Promise<Result<float64, string>> => {
		detachClient(c);
		return await stopServer(s);
	}));
}
