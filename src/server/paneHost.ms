import { ensureDir, isDir, readFileBytes, remove, writeFileBytes } from "std/fs";
import { PreviousMode } from "./holderProtocol";
import { Seed } from "../pty/remote";
import { Shell, closed, localCwd, opened } from "../controller/shell";
import { paneEnv } from "../controller/ptySpec";
import { HeldExit } from "./holderProtocol";
import {
	HOLDER_DIAL_MS, HeldTerm, HolderLink, SIGHUP_NUMBER, SIGKILL_NUMBER, SIGTERM_NUMBER, adoptTerm, askForeground, current, drain,
	goodbye, input, open as openLink, releaseHeld, resizeHeld, shutDownAt, signal as signalHeld, spawn,
} from "./holderLink";
import { connectToUnix } from "./transport";
import { GoodbyeMode } from "./holderProtocol";
import { Drained, Where, label } from "../controller/io";
import { TermError } from "../controller/term";
import { NativePty, exitCode, readsUnseen as nativeReadsUnseen, wait, write as writeNative } from "../pty/pty";
import { PtyError } from "../pty/transport";
import { CellRect, PaneId } from "../workspace/tree";
import { EventKind, WorkspaceEvent } from "../workspace/workspace";
import { ScreenFormat } from "./protocol";
import { ContextWatch, create, looked, refresh } from "../controller/context";
import { syncCheckout } from "../controller/checkout";
import { PaneContext, copied } from "../workspace/paneContext";
import { ProgramReport } from "../vt/programStatus";

export interface HostLaunch {
	command: string;
	shellScripts: string | null;
	startIn: string | null;
	originCwd: boolean;
}

export interface PaneSink {
	output: (pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64) => void;
	exit: (pane: PaneId, code: int32) => void;
	failed: (pane: PaneId, failure: string) => void;
	room: (pane: PaneId) => boolean;
	changed: () => void;
	replaced: (pane: PaneId) => void;
}

export enum PaneHostError {
	UnknownPane,
	SnapshotUnavailable,
	SnapshotTooLarge,
}

export struct Shot {
	format: ScreenFormat;
	bytes: Vec<uint8>;
	seq: int64;
}

export interface HostedPane {
	id: PaneId;
	shell: Shell;
	native: NativePty | null;
	draining: boolean;
	again: boolean;
	held: boolean;
	context: ContextWatch;
	fed: uint64;
	ended: boolean;
	link: HolderLink | null;
}

export type HolderStart = () => Promise<Result<HolderLink, string>>;

const STOP_LADDER: int32[] = [SIGHUP_NUMBER, 500, SIGTERM_NUMBER, 500, SIGKILL_NUMBER, 2000];
export const RELINK_GAP_MS: float64 = 5000;
export const RELINK_WAIT_MS: int32 = 5000;

export interface PaneHost {
	launch: HostLaunch;
	sink: PaneSink;
	focused: PaneId | null;
	panes: HostedPane[];
	startHolder: HolderStart | null;
	link: HolderLink | null;
	links: HolderLink[];
	linking: Promise<Result<HolderLink, string>> | null;
	starting: PaneId[];
	cancelled: PaneId[];
	screens: string;
	relinkedAt: Map<string, float64>;
	relinks: Promise<void>[];
	disconnected: Map<string, string>;
	settled: boolean;
	stopping: boolean;
}

// With `startHolder` every program runs in a holder, started before the first one needs it.
// `screens` is where a handover leaves each pane's exact screen for the next server.
export function open(
	this typeof PaneHost,
	launch: HostLaunch,
	sink: PaneSink,
	startHolder: HolderStart | null = null,
	screens: string = "",
): PaneHost {
	return {
		launch: launch, sink: sink, focused: null, panes: [],
		startHolder: startHolder, link: null, links: [], linking: null, starting: [], cancelled: [], screens: screens,
		relinkedAt: new Map(), relinks: [], disconnected: new Map(), settled: false, stopping: false,
	};
}

function screenPath(this h: PaneHost, id: PaneId): string { return `${h.screens}/${id as int32}.bin`; }

function saveScreen(this h: PaneHost, id: PaneId, bytes: Vec<uint8>): void {
	if (h.screens == "" || !ensureDir(h.screens).ok) { return; }
	const wrote = writeFileBytes(h.screenPath(id), bytes);
	if (!wrote.ok) { h.sink.failed(id, `its screen was not saved for the next server: ${wrote.error.toString()}`); }
}

// Read once: a screen saved before a crash is older than what the holder ran since.
function savedScreen(this h: PaneHost, id: PaneId, handover: boolean, rect: CellRect): Seed | null {
	if (h.screens == "") { return null; }
	const path = h.screenPath(id);
	const read = readFileBytes(path);
	const _removed = remove(path);
	if (!handover || !read.ok) { return null; }
	return { native: true, cols: rect.cols, rows: rect.rows, bytes: [...read.value] };
}

async function holder(this h: PaneHost, start: HolderStart): Promise<Result<HolderLink, string>> {
	const link = h.link;
	if (link !== null && !link.closed) { return Result.ok(link); }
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
	link.relink = (why: string): void => { h.relinks.push(h.relink(link, why)); };
}

// Only this server's side of the link failed: a holder still there is taken over again, at most once in
// RELINK_GAP_MS, and each pane's screen is rebuilt from its tail. Past that, its programs run on for the
// next server to adopt; a holder that no longer answers took them with it.
async function relink(this h: PaneHost, lost: HolderLink, why: string): Promise<void> {
	const instance = lost.welcome?.instance ?? "";
	const theirs = h.panes.filter((p: HostedPane): boolean => p.link === lost && !p.ended);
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
		for (const pane of theirs) {
			if (h.paneOf(pane.id) !== pane) { continue; }
			const id = pane.id;
			h.panes = h.panes.filter((p: HostedPane): boolean => p !== pane);
			h.starting.push(id);
			await closed(pane.shell);
			const waiting = link.waiting.get(id as uint32) ?? null;
			const refused = waiting === null ? TermError.PtyOpenFailed :
				await h.adoptHeld(link, id, { x: 0, y: 0, cols: waiting.cols, rows: waiting.rows });
			h.starting = h.starting.filter((p: PaneId): boolean => p != id);
			const cancelled = h.cancelled.includes(id);
			h.cancelled = h.cancelled.filter((p: PaneId): boolean => p != id);
			if (cancelled) {
				await h.stop(id);
				continue;
			}
			if (refused !== null) { h.sink.exit(id, 128 + SIGKILL_NUMBER); }
			h.sink.replaced(id);
		}
		if (!h.settled) { return; }
		for (const id of [...link.waiting.keys()]) {
			link.waiting.delete(id);
			link.signalHeld(id, SIGKILL_NUMBER);
			link.releaseHeld(id);
		}
		return;
	}
	if (got.error == "") {
		lost.log(`haro server: ${why}; holder ${instance} is gone, and its programs with it`);
		for (const pane of theirs) {
			if (h.paneOf(pane.id) === pane) { h.heldTerm(pane).exited({ code: 128 + SIGKILL_NUMBER, signal: SIGKILL_NUMBER }); }
		}
		return;
	}
	lost.log(`haro server: ${why}; holder ${instance} was not linked again (${got.error}): its terminals wait for the next server`);
	h.disconnected.set(instance, lost.path);
}

// A relink in flight ends before a stop or handover speaks to the holders, so the holder it takes back, or leaves
// disconnected, hears the goodbye too.
async function settleRelinks(this h: PaneHost): Promise<void> {
	const relinks = h.relinks;
	h.relinks = [];
	for (const relinking of relinks) { await relinking; }
}

// Err "" when no holder answers at the path any more.
async function relinkTo(this h: PaneHost, lost: HolderLink, allowed: boolean): Promise<Result<HolderLink, string>> {
	if (h.stopping) { return Result.err("the server is stopping"); }
	const dialed = await connectToUnix(lost.path, HOLDER_DIAL_MS);
	if (!dialed.ok) { return Result.err(""); }
	if (!allowed || h.stopping) {
		dialed.value.close();
		return Result.err(allowed ? "the server is stopping" : `it was lost again within ${RELINK_GAP_MS} ms`);
	}
	return await HolderLink.openLink(dialed.value, lost.log, lost.path, RELINK_WAIT_MS);
}

// Holders that outlived the last server: their terminals wait for the panes of the kept workspace to
// claim them. New terminals go to one of this build that is not draining; the others are told to drain,
// so they keep what they run and exit once it ends.
export function adopt(this h: PaneHost, links: HolderLink[]): void {
	for (const link of links) {
		h.own(link);
		if (h.link === null && link.current()) {
			h.link = link;
		} else {
			link.drain();
		}
	}
}

function claimable(this h: PaneHost, id: PaneId): HolderLink | null {
	for (const link of h.links) {
		if (link.waiting.has(id as uint32)) { return link; }
	}
	return null;
}

// Every terminal no pane claimed: nobody can reach it, so it must not live. From here on a terminal a relinked
// holder runs that no pane holds is ended at once, since every kept pane has claimed its own by now.
export function dropUnclaimed(this h: PaneHost): int32 {
	h.settled = true;
	let dropped: int32 = 0;
	for (const link of h.links) {
		for (const id of [...link.waiting.keys()]) {
			link.waiting.delete(id);
			link.signalHeld(id, SIGKILL_NUMBER);
			link.releaseHeld(id);
			dropped += 1;
		}
	}
	return dropped;
}

export function paneOf(this h: PaneHost, id: PaneId): HostedPane | null {
	for (const pane of h.panes) {
		if (pane.id == id) { return pane; }
	}
	return null;
}

async function cwdFor(this h: PaneHost, origin: PaneId | null): Promise<string | null> {
	const start = h.launch.startIn;
	if (!h.launch.originCwd || origin === null) { return start; }
	const from = h.paneOf(origin);
	if (from === null) { return start; }
	return (await localCwd(from.shell)) ?? start;
}

function deliver(this h: PaneHost, id: PaneId, drained: Drained): TermError | null {
	let refused: TermError | null = null;
	for (const f of drained.failures) {
		if (!f.started && refused === null) { refused = f.error; }
		h.sink.failed(id, `${f.where.label()}: ${f.error}`);
	}
	for (let i = 0; i < drained.output.length; i++) {
		h.sink.output(id, drained.output[i].seq, drained.output[i].bytes, drained.output[i].readAt);
	}
	const exit = drained.exit;
	if (exit !== null) { h.sink.exit(id, exit.code); }
	return refused;
}

async function start(
	this h: PaneHost,
	id: PaneId,
	origin: PaneId | null,
	rect: CellRect,
	kept: string = "",
	context: PaneContext | null = null,
): Promise<TermError | null> {
	const claimed = h.claimable(id);
	if (claimed !== null) { return await h.adoptHeld(claimed, id, rect, context); }
	const start = h.startHolder;
	if (start !== null) {
		h.starting.push(id);
		const refused = await h.startHeldWith(start, id, origin, rect, kept);
		h.starting = h.starting.filter((p: PaneId): boolean => p != id);
		h.cancelled = h.cancelled.filter((p: PaneId): boolean => p != id);
		return refused;
	}
	const cwd = kept != "" && isDir(kept) ? kept : await h.cwdFor(origin ?? h.focused);
	const shell = new Shell({
		command: h.launch.command,
		cwd: cwd,
		recording: null,
		shellScripts: h.launch.shellScripts,
		paneId: id as int32,
	}, true);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	shell.fit(rect.cols, rect.rows, 0, 0);
	const first = await shell.output();
	const failed = first === null ? null : h.deliver(id, first);
	if (failed !== null) {
		await closed(shell);
		return failed;
	}
	const native = await shell.nativeId();
	const pane: HostedPane = {
		id: id,
		shell: shell,
		native: native < 0 ? null : { id: native },
		draining: false,
		again: false,
		held: false,
		context: ContextWatch.create(id),
		fed: 0,
		ended: false,
		link: null,
	};
	h.panes.push(pane);
	await h.contextChanged(pane);
	return null;
}

async function startHeldWith(
	this h: PaneHost,
	start: HolderStart,
	id: PaneId,
	origin: PaneId | null,
	rect: CellRect,
	kept: string,
): Promise<TermError | null> {
	const cwd = kept != "" && isDir(kept) ? kept : await h.cwdFor(origin ?? h.focused);
	const link = await h.holder(start);
	if (!link.ok) {
		h.sink.failed(id, `no holder for the program: ${link.error}`);
		return TermError.PtyOpenFailed;
	}
	if (h.cancelled.includes(id)) { return null; }
	return await h.startHeld(link.value, id, rect, cwd);
}

// The program runs in the holder: its output feeds this pane's screen as a local read would, and
// the screen's replies go back to it as input.
async function startHeld(this h: PaneHost, link: HolderLink, id: PaneId, rect: CellRect, cwd: string | null): Promise<TermError | null> {
	const shell = new Shell({
		command: h.launch.command, cwd: cwd, recording: null,
		shellScripts: h.launch.shellScripts, paneId: id as int32,
	}, true, null, true);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	shell.fit(rect.cols, rect.rows, 0, 0);
	const pane: HostedPane = {
		id: id, shell: shell, native: null, draining: false, again: false, held: false,
		context: ContextWatch.create(id), fed: 0, ended: false, link: link,
	};
	const failed = await link.spawn(id as uint32, {
		commandLine: h.launch.command, cols: rect.cols, rows: rect.rows, cwd: cwd,
		cellWidth: 0, cellHeight: 0, shellScripts: h.launch.shellScripts, env: paneEnv(id as int32),
	}, h.heldTerm(pane));
	if (failed !== null) {
		await closed(shell);
		h.sink.failed(id, `the holder did not start the program: ${failed}`);
		return TermError.PtyOpenFailed;
	}
	if (h.cancelled.includes(id)) {
		link.signalHeld(id as uint32, SIGKILL_NUMBER);
		link.releaseHeld(id as uint32);
		await closed(shell);
		return null;
	}
	h.panes.push(pane);
	await h.contextChanged(pane);
	return null;
}

// A terminal the holder kept across the last server: its screen comes back from the snapshot the last
// server saved on a handover (exact), or else from the holder's tail; full-screen programs repaint after
// a tail.
// After a handover the pane also gets back what its kept context recorded of the program (its status reports, ended
// and seen turns), which the screen does not carry; after a crash only the tail speaks for it.
async function adoptHeld(
	this h: PaneHost,
	link: HolderLink,
	id: PaneId,
	rect: CellRect,
	kept: PaneContext | null = null,
): Promise<TermError | null> {
	const handover = link.welcome?.previous == PreviousMode.Handover;
	const saved = h.savedScreen(id, handover, rect);
	const shell = new Shell({
		command: h.launch.command, cwd: null, recording: null,
		shellScripts: h.launch.shellScripts, paneId: id as int32,
	}, true, saved, true);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	const pane: HostedPane = {
		id: id, shell: shell, native: null, draining: false, again: false, held: false,
		context: ContextWatch.create(id), fed: 0, ended: false, link: link,
	};
	const waiting = link.adoptTerm(id as uint32, h.heldTerm(pane));
	if (waiting === null) {
		await closed(shell);
		return TermError.PtyOpenFailed;
	}
	shell.fit(waiting.cols, waiting.rows, 0, 0);
	if (handover && kept !== null) {
		const programs: ProgramReport[] = [...kept.programs];
		shell.restorePrograms(move programs, kept.turns);
		pane.context.value.seen = kept.seen < kept.turns ? kept.seen : kept.turns;
	}
	h.panes.push(pane);
	if (waiting.bytes.length > 0) { h.heldTerm(pane).output(waiting.bytes); }
	const exit = waiting.exit;
	if (exit !== null) { h.heldTerm(pane).exited(exit); }
	h.resize(id, rect.cols, rect.rows);
	if (saved === null && exit === null && rect.rows > 1) {
		link.resizeHeld(id as uint32, { cols: rect.cols, rows: rect.rows - 1, cellWidth: 0, cellHeight: 0 });
		link.resizeHeld(id as uint32, { cols: rect.cols, rows: rect.rows, cellWidth: 0, cellHeight: 0 });
	}
	await h.contextChanged(pane);
	return null;
}

function heldTerm(this h: PaneHost, pane: HostedPane): HeldTerm {
	return {
		output: (bytes: uint8[]): void => {
			const first = pane.fed + 1;
			pane.fed += bytes.length as uint64;
			pane.shell.feed(first, pane.fed, [...bytes]);
			if (h.paneOf(pane.id) === pane) { h.drain(pane); }
		},
		exited: (exit: HeldExit): void => {
			pane.ended = true;
			const signal = exit.signal ?? 0;
			pane.shell.exited(exit.code ?? 128 + signal, signal);
			if (h.paneOf(pane.id) === pane) { h.drain(pane); }
		},
	};
}

async function heldForeground(this h: PaneHost, pane: HostedPane): Promise<void> {
	const link = pane.link;
	if (link === null) { return; }
	const got = await link.askForeground(pane.id as uint32);
	if (got === null) { return; }
	pane.shell.heldForeground(got.busy, got.pgid);
}

async function replied(this h: PaneHost, pane: HostedPane): Promise<void> {
	const link = pane.link;
	if (link === null) { return; }
	const replies = await pane.shell.replies();
	if (replies.length > 0) { const _sent = link.input(pane.id as uint32, replies); }
}

async function stop(this h: PaneHost, id: PaneId): Promise<void> {
	const pane = h.paneOf(id);
	if (pane === null) {
		if (h.starting.includes(id)) { h.cancelled.push(id); }
		return;
	}
	h.panes = h.panes.filter((p: HostedPane): boolean => !(p.id == id));
	const link = pane.link;
	if (link !== null) {
		link.signalHeld(id as uint32, SIGKILL_NUMBER);
		link.releaseHeld(id as uint32);
	}
	await closed(pane.shell);
}

export function resize(this h: PaneHost, id: PaneId, cols: int32, rows: int32): void {
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	pane.shell.fit(cols, rows, 0, 0);
	pane.shell.settleSize();
	pane.link?.resizeHeld(id as uint32, { cols: cols, rows: rows, cellWidth: 0, cellHeight: 0 });
}

export async function reopen(
	this h: PaneHost,
	id: PaneId,
	rect: CellRect,
	kept: string,
	context: PaneContext | null = null,
): Promise<TermError | null> {
	await h.stop(id);
	return await h.start(id, null, rect, kept, context);
}

export async function apply(this h: PaneHost, e: WorkspaceEvent): Promise<TermError | null> {
	if (e.kind == EventKind.PaneOpened) {
		return await h.start(e.pane, e.origin, e.rect);
	}
	if (e.kind == EventKind.PaneResized) {
		h.resize(e.pane, e.rect.cols, e.rect.rows);
	} else if (e.kind == EventKind.PaneClosed) {
		await h.stop(e.pane);
	} else if (e.kind == EventKind.FocusChanged) {
		h.focused = e.pane;
	}
	return null;
}

async function contextChanged(this h: PaneHost, pane: HostedPane): Promise<void> {
	try {
		await h.heldForeground(pane);
		const changed = await refresh(pane.shell, pane.context);
		if (changed && h.paneOf(pane.id) === pane) { h.sink.changed(); }
	} catch (error) {
		h.sink.failed(pane.id, `metadata: ${error}`);
	}
}

export async function sync(this h: PaneHost, id: PaneId): Promise<string> {
	const pane = h.paneOf(id);
	if (pane === null) { return `pane ${id as int32} does not exist`; }
	const checkout = pane.context.checkout;
	if (checkout.upstream == "") { return `pane ${id as int32} is not on a branch that tracks an upstream`; }
	const sharing = (): HostedPane[] =>
		h.panes.filter((p: HostedPane): boolean => p.context.checkout.root == checkout.root);
	if (sharing().some((p: HostedPane): boolean => p.context.syncing)) { return ""; }
	for (const p of sharing()) {
		p.context.syncing = true;
		p.context.value.syncing = true;
	}
	h.sink.changed();
	const failed = await syncCheckout(checkout.root, checkout.branch);
	for (const p of sharing()) {
		p.context.syncing = false;
		p.context.syncError = failed == "" ? "" : `sync ${checkout.branch}: ${failed}`;
		p.context.loaded = false;
		await h.contextChanged(p);
	}
	return failed;
}

export function looked(this h: PaneHost, id: PaneId, turns: uint64): boolean {
	const pane = h.paneOf(id);
	return pane !== null && pane.context.looked(turns);
}

export function contexts(this h: PaneHost): PaneContext[] {
	return h.panes.map((p: HostedPane): PaneContext => p.context.value.copied());
}

function drain(this h: PaneHost, pane: HostedPane): void {
	if (pane.draining) {
		pane.again = true;
		return;
	}
	pane.again = false;
	pane.held = !h.sink.room(pane.id);
	if (pane.held) { return; }
	pane.draining = true;
	pane.shell.output().then((drained: Drained | null): void => {
		pane.draining = false;
		if (h.paneOf(pane.id) !== pane) { return; }
		if (drained !== null) {
			const _refused = h.deliver(pane.id, drained);
			if (drained.more) { pane.again = true; }
		}
		const _replied = h.replied(pane);
		const _metadata = h.contextChanged(pane);
		if (pane.again) { h.drain(pane); }
	}).catch((e: Error): void => {
		pane.draining = false;
		h.sink.failed(pane.id, `output: ${e}`);
	});
}

export function wake(this h: PaneHost): void {
	for (const pane of h.panes) {
		if (pane.ready()) { h.drain(pane); }
	}
}

function ready(this pane: HostedPane): boolean {
	const native = pane.native;
	if (native === null) { return true; }
	const ready = native.wait(0);
	return !ready.ok || ready.value;
}

export function holding(this h: PaneHost): boolean {
	return h.panes.some((pane: HostedPane): boolean => pane.held);
}

export function release(this h: PaneHost): void {
	for (const pane of h.panes) {
		if (pane.held) { h.drain(pane); }
	}
}

export function write(this h: PaneHost, id: PaneId, bytes: Vec<uint8>): boolean {
	const pane = h.paneOf(id);
	if (pane === null) { return false; }
	const link = pane.link;
	if (link !== null) {
		if (!link.input(id as uint32, bytes)) { h.sink.failed(id, `${Where.Text.label()}: ${TermError.WriteFailed}`); }
		return true;
	}
	const native = pane.native;
	if (native === null) {
		pane.shell.write(bytes);
		return true;
	}
	const wrote = native.writeNative(bytes);
	if (!wrote.ok && native.exitCode() === null) {
		const error = wrote.error == PtyError.Backlogged ? TermError.InputBacklogged : TermError.WriteFailed;
		h.sink.failed(id, `${Where.Text.label()}: ${error}`);
	}
	return true;
}

export function readsUnseen(this h: PaneHost, id: PaneId): boolean {
	const native = h.paneOf(id)?.native ?? null;
	return native !== null && native.nativeReadsUnseen();
}

export async function busy(this h: PaneHost, id: PaneId): Promise<boolean> {
	const pane = h.paneOf(id);
	if (pane === null) { return false; }
	await h.heldForeground(pane);
	return await pane.shell.busy();
}

export async function pwd(this h: PaneHost, id: PaneId): Promise<string | null> {
	const pane = h.paneOf(id);
	if (pane === null) { return null; }
	return await pane.shell.pwd();
}

export async function title(this h: PaneHost, id: PaneId): Promise<string | null> {
	const pane = h.paneOf(id);
	if (pane === null) { return null; }
	return await pane.shell.title();
}

export async function snapshot(
	this h: PaneHost,
	id: PaneId,
	wanted: ScreenFormat,
	limit: int32,
): Promise<Result<Shot, PaneHostError>> {
	const pane = h.paneOf(id);
	if (pane === null) { return Result.err(PaneHostError.UnknownPane); }
	if (wanted == ScreenFormat.Native) {
		const native = await pane.shell.snapshot(true);
		if (native !== null && native.bytes.length <= limit) {
			return Result.ok({ format: ScreenFormat.Native, bytes: native.bytes, seq: native.seq });
		}
	}
	const replayed = await pane.shell.snapshot(false);
	if (replayed === null) { return Result.err(PaneHostError.SnapshotUnavailable); }
	if (replayed.bytes.length > limit) { return Result.err(PaneHostError.SnapshotTooLarge); }
	return Result.ok({ format: ScreenFormat.VtBytes, bytes: replayed.bytes, seq: replayed.seq });
}

// Server stop: hang up every held program, then terminate and kill what is left, and let the holder exit.
export async function endHeld(this h: PaneHost): Promise<void> {
	h.stopping = true;
	await h.settleRelinks();
	const live = (): HostedPane[] => h.panes.filter((p: HostedPane): boolean => p.link !== null && !p.link.closed && !p.ended);
	for (let step = 0; step < STOP_LADDER.length && live().length > 0; step += 2) {
		for (const pane of live()) { pane.link?.signalHeld(pane.id as uint32, STOP_LADDER[step]); }
		const deadline = performance.now() + (STOP_LADDER[step + 1] as float64);
		while (live().length > 0 && performance.now() < deadline) { await sleepAsync(10); }
	}
	for (const link of h.links) { await link.goodbye(GoodbyeMode.Shutdown); }
	const disconnected = [...h.disconnected.values()];
	h.disconnected.clear();
	for (const path of disconnected) { await shutDownAt(path); }
}

// Planned restart: every held program keeps running, and each screen is saved exactly for the next
// server, which adopts the holders.
export async function handover(this h: PaneHost): Promise<void> {
	h.stopping = true;
	await h.settleRelinks();
	for (const pane of h.panes) {
		if (pane.link === null || pane.ended) { continue; }
		const shot = await pane.shell.snapshot(true);
		if (shot !== null) { h.saveScreen(pane.id, shot.bytes); }
	}
	for (const link of h.links) { await link.goodbye(GoodbyeMode.Handover); }
}

export async function closeAll(this h: PaneHost): Promise<void> {
	const all = h.panes;
	h.panes = [];
	for (const pane of all) { await closed(pane.shell); }
}
