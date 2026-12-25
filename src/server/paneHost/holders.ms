import { closed } from "../../controller/shell";
import { TermError } from "../../controller/term";
import { copied } from "../../workspace/paneContext";
import { PaneId, cellRect } from "../../workspace/tree";
import {
	Greeting,
	HOLDER_DIAL_MS,
	HolderLink,
	SIGKILL_NUMBER,
	current,
	drain,
	endHeldTerm,
	failSpawns,
	goodbye,
	open as openLink,
	shutDownAt,
	signal as signalHeld,
	takeSpawns,
} from "../holderLink";
import { GoodbyeMode } from "../holderProtocol";
import { connectToUnix } from "../transport";
import { adoptHeld, heldTerm } from "./held";
import { saveScreen } from "./savedScreens";
import {
	HolderStart,
	HostedPane,
	PaneHost,
	paneOf,
	standsIn,
	stop,
} from "./state";
import { STOP_LADDER, scopeOf, sweep } from "./sweep";

export const RELINK_GAP_MS: float64 = 5000;
export const RELINK_WAIT_MS: int32 = 5000;

export async function holder(
	this h: PaneHost,
	start: HolderStart,
): Promise<Result<HolderLink, string>> {
	const link = h.link;
	if (link !== null && !link.closed) {
		if (!link.silent) { return Result.ok(link); }
		h.link = null;
		link.drain();
	}
	const pending = h.linking;
	if (pending !== null) {
		const _settled = await pending;
		return await h.holder(start);
	}
	const linking = start();
	h.linking = linking;
	const got = await linking;
	h.linking = null;
	if (got.ok) {
		h.link = got.value;
		h.own(got.value);
	}
	return got;
}

function own(this h: PaneHost, link: HolderLink): void {
	h.links.push(link);
	link.relink = (why: string): void => { h.recoveries.push(h.relink(link, why)); };
	link.gone = (panes: uint32[]): void => { h.sweepLater([link.path], panes); };
}

// Closing a terminal only hangs up, so what ran in a holder that is gone may
// have outlived it. A holder that still answers keeps its programs.
async function sweepLost(
	h: PaneHost,
	holders: string[],
	panes: uint32[],
): Promise<void> {
	const scopes: string[] = [];
	for (const holder of holders) {
		const dialed = await connectToUnix(holder, HOLDER_DIAL_MS);
		if (dialed.ok) {
			dialed.value.close();
			continue;
		}
		for (const pane of panes) { scopes.push(scopeOf(holder, pane)); }
	}
	await sweep(scopes);
}

export function sweepLater(
	this h: PaneHost,
	holders: string[],
	panes: uint32[],
): void {
	h.recoveries.push(sweepLost(h, holders, panes));
}

function endWaiting(this link: HolderLink): int32 {
	const ids = [...link.waiting.keys()];
	for (const id of ids) {
		link.waiting.delete(id);
		link.endHeldTerm(id);
	}
	return ids.length;
}

async function takeBack(
	this h: PaneHost,
	link: HolderLink,
	pane: HostedPane,
): Promise<void> {
	if (h.paneOf(pane.id) !== pane) { return; }
	const id = pane.id;
	h.panes = h.panes.filter((p: HostedPane): boolean => p !== pane);
	h.starting.push(id);
	await closed(pane.shell);
	const waiting = link.waiting.get(id as uint32) ?? null;
	const refused =
		waiting === null
			? TermError.PtyOpenFailed
			: await h.adoptHeld(
				link,
				id,
				cellRect(0, 0, waiting.cols, waiting.rows),
				pane.context.value.copied(),
			);
	h.starting = h.starting.filter((p: PaneId): boolean => p != id);
	const cancelled = h.cancelled.includes(id);
	h.cancelled = h.cancelled.filter((p: PaneId): boolean => p != id);
	if (cancelled) {
		await h.stop(id);
		return;
	}
	if (refused !== null) { h.sink.exit(id, 128 + SIGKILL_NUMBER); }
	h.sink.replaced(id);
}

// Only this server's side of the link failed: a holder still there is taken
// over again, at most once in RELINK_GAP_MS, and each pane's screen is rebuilt
// from its tail. Past that, its programs run on for the next server to adopt; a
// holder that no longer answers took them with it.
async function relink(
	this h: PaneHost,
	lost: HolderLink,
	why: string,
): Promise<void> {
	const instance = lost.welcome?.instance ?? lost.path;
	const theirs = h.panes.filter(
		(p: HostedPane): boolean => p.link === lost && !p.ended,
	);
	h.links = h.links.filter((l: HolderLink): boolean => l !== lost);
	const now = performance.now();
	const last = h.relinkedAt.get(instance) ?? -RELINK_GAP_MS;
	h.relinkedAt.set(instance, now);
	const relinking = h.relinkTo(lost, now - last >= RELINK_GAP_MS);
	if (h.link === lost) {
		h.link = null;
		h.linking = relinking;
	}
	const got = await relinking;
	if (h.linking === relinking) { h.linking = null; }
	if (got.ok) {
		const link = got.value;
		lost.log(`haro server: ${why}; linked to holder ${instance} again`);
		if (h.link === null && link.current()) { h.link = link; }
		h.own(link);
		link.takeSpawns(lost);
		for (const pane of theirs) { await h.takeBack(link, pane); }
		if (h.settled) { const _ended = link.endWaiting(); }
		return;
	}
	lost.failSpawns();
	if (got.error == "") {
		lost.log(
			`haro server: ${why}; holder ${instance} is gone, ` +
				"and its programs with it",
		);
		h.sweepLater(
			[lost.path],
			theirs.map((p: HostedPane): uint32 => p.id as uint32),
		);
		for (const pane of theirs) {
			if (h.paneOf(pane.id) === pane) {
				h.heldTerm(pane).exited({
					code: 128 + SIGKILL_NUMBER,
					signal: SIGKILL_NUMBER,
				});
			}
		}
		return;
	}
	lost.log(
		`haro server: ${why}; holder ${instance} was not linked again ` +
			`(${got.error}): its terminals wait for the next server`,
	);
	h.disconnected.set(instance, lost.path);
}

// A relink in flight ends before a stop or handover speaks to the holders, so
// the holder it takes back, or leaves disconnected, hears the goodbye too. A
// sweep in flight ends first as well, since the next server knows nothing of it.
async function settleRecoveries(this h: PaneHost): Promise<void> {
	const recoveries = h.recoveries;
	h.recoveries = [];
	for (const recovery of recoveries) { await recovery; }
}

// Err "" when no holder answers at the path any more.
async function relinkTo(
	this h: PaneHost,
	lost: HolderLink,
	allowed: boolean,
): Promise<Result<HolderLink, string>> {
	if (h.stopping) { return Result.err("the server is stopping"); }
	const dialed = await connectToUnix(lost.path, HOLDER_DIAL_MS);
	if (!dialed.ok) { return Result.err(""); }
	if (!allowed || h.stopping) {
		dialed.value.close();
		return Result.err(
			allowed
				? "the server is stopping"
				: `it was lost again within ${RELINK_GAP_MS} ms`,
		);
	}
	return await HolderLink.openLink(
		dialed.value,
		lost.log,
		lost.path,
		RELINK_WAIT_MS,
	);
}

// Holders that outlived the last server: their terminals wait for the panes of
// the kept workspace to claim them. New terminals go to one of this build that
// is not draining; the others are told to drain, so they keep what they run and
// exit once it ends.
export function adopt(this h: PaneHost, links: HolderLink[]): void {
	for (const link of links) {
		h.own(link);
		h.employ(link);
	}
}

function employ(this h: PaneHost, link: HolderLink): void {
	if (h.link === null && link.current()) {
		h.link = link;
	} else {
		link.drain();
	}
}

// Holders that have not answered yet: a kept pane whose program one of them
// runs stands in for it, so no second copy of the program starts.
export function expect(this h: PaneHost, silent: Greeting[]): void {
	h.expected = silent;
}

function standingInFor(this h: PaneHost, link: HolderLink): HostedPane[] {
	return h.panes.filter((p: HostedPane): boolean => p.link === link && !p.ended);
}

async function met(
	this h: PaneHost,
	link: HolderLink,
	failed: string | null,
): Promise<void> {
	if (h.stopping) { return; }
	const theirs = h.standingInFor(link);
	if (failed !== null) {
		link.conn.close();
		await h.relink(link, failed);
		return;
	}
	h.employ(link);
	for (const pane of theirs) { await h.takeBack(link, pane); }
	const _ended = link.endWaiting();
}

// Two holders can run a terminal of one pane, when it moved to the second while
// the first did not answer: the one the workspace was kept with is the pane's.
export function claimable(
	this h: PaneHost,
	id: PaneId,
	holder: string,
): HolderLink | null {
	const running = h.links.filter(
		(l: HolderLink): boolean => l.waiting.has(id as uint32),
	);
	const last = running.find((l: HolderLink): boolean => l.path == holder);
	return last ?? (running.length > 0 ? running[0] : null);
}

// Every terminal no pane claimed: nobody can reach it, so it must not live.
// From here on a terminal a relinked holder runs that no pane holds is ended at
// once, since every kept pane has claimed its own by now. A holder no pane
// stands in for is let go with what it runs, for the next server.
export function dropUnclaimed(this h: PaneHost): int32 {
	h.settled = true;
	let dropped: int32 = 0;
	for (const link of h.links) { dropped += link.endWaiting(); }
	const expected = h.expected;
	h.expected = [];
	for (const g of expected) {
		const link = g.link;
		if (h.standingInFor(link).length == 0) {
			link.conn.close();
			continue;
		}
		h.own(link);
		g.met.then((failed: string | null): void => {
			h.recoveries.push(h.met(link, failed));
		});
	}
	return dropped;
}

// Server stop: hang up every held program, then terminate and kill what is
// left, and let the holder exit.
export async function endHeld(this h: PaneHost): Promise<void> {
	h.stopping = true;
	await h.settleRecoveries();
	const live = (): HostedPane[] =>
		h.panes.filter(
			(p: HostedPane): boolean => p.link !== null && !p.link.closed && !p.ended,
		);
	for (const step of STOP_LADDER) {
		if (live().length == 0) { break; }
		for (const pane of live()) {
			pane.link?.signalHeld(pane.id as uint32, step.signal);
		}
		const deadline = performance.now() + step.waitMs;
		while (live().length > 0 && performance.now() < deadline) {
			await sleepAsync(10);
		}
	}
	for (const link of h.links) { await link.goodbye(GoodbyeMode.Shutdown); }
	const disconnected = [...h.disconnected.values()];
	h.disconnected.clear();
	for (const path of disconnected) { await shutDownAt(path); }
}

// Planned restart: every held program keeps running, and each screen is saved
// exactly for the next server, which adopts the holders.
export async function handover(this h: PaneHost): Promise<void> {
	h.stopping = true;
	await h.settleRecoveries();
	for (const pane of h.panes) {
		if (pane.link === null || pane.ended || pane.standsIn()) { continue; }
		const shot = await pane.shell.snapshot(true);
		if (shot !== null) { h.saveScreen(pane.id, shot.bytes); }
	}
	for (const link of h.links) { await link.goodbye(GoodbyeMode.Handover); }
}
