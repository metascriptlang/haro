import {
	ForegroundIsPayload,
	GoodbyeMode,
	HOLDER_VERSION,
	HeldExit,
	HolderDecoder,
	HolderFrame,
	KIND_BYE,
	KIND_EXITED,
	KIND_FOREGROUND_IS,
	KIND_OUTPUT,
	KIND_SPAWNED,
	KIND_SPAWN_FAILED,
	KIND_TAIL,
	KIND_WELCOME,
	ResizePayload,
	SpawnPayload,
	WelcomePayload,
	create,
	encodeDrain,
	encodeForeground,
	encodeGoodbye,
	encodeHello,
	encodeInput,
	encodeRelease,
	encodeResize,
	encodeSignal,
	encodeSpawn,
	parseExitedPayload,
	parseForegroundIsPayload,
	parseSpawnFailedPayload,
	parseWelcomePayload,
	push,
} from "./holderProtocol";
import { CloseReason, Connection, connectToUnix } from "./transport";
import { append } from "../pty/bytes";
import { HARO_BUILD } from "./buildVersion";
import { anotherLogin, loginSession } from "./loginSession";

export const WELCOME_MS: int32 = 10000;
export const BYE_MS: int32 = 6000;
export const HOLDER_DIAL_MS: int32 = 500;
const ANSWER_MS: int32 = 3000;
const HOLDER_GONE = "the holder is gone";
export const HOLDER_SILENT = "the holder does not answer";
export const SIGHUP_NUMBER: int32 = 1;
export const SIGKILL_NUMBER: int32 = 9;
export const SIGTERM_NUMBER: int32 = 15;

// Where one terminal the holder runs for this server delivers what its program does.
export interface HeldTerm {
	output: (bytes: uint8[]) => void;
	exited: (exit: HeldExit) => void;
}

function ignoreFailure(failure: string | null): void {}
function ignoreStart(started: Result<HolderLink, string>): void {}
function ignoreAnswer(answer: ForegroundIsPayload | null): void {}
function ignoreEnd(ended: boolean): void {}

class Spawning {
	readonly pane: uint32;
	readonly spec: SpawnPayload;
	readonly term: HeldTerm;
	resolve: (started: Result<HolderLink, string>) => void = ignoreStart;

	constructor(pane: uint32, spec: SpawnPayload, term: HeldTerm) {
		this.pane = pane;
		this.spec = spec;
		this.term = term;
	}
}

// A terminal the holder ran before this server linked to it: its tail and any output since wait here
// until the server adopts it, or kills it when no pane of the kept workspace claims it.
export class Waiting {
	readonly cols: int32;
	readonly rows: int32;
	bytes: uint8[] = [];
	exit: HeldExit | null;
	tailed: boolean = false;

	constructor(cols: int32, rows: int32, exit: HeldExit | null) {
		this.cols = cols;
		this.rows = rows;
		this.exit = exit;
	}
}

class Asking {
	readonly pane: uint32;
	resolve: (answer: ForegroundIsPayload | null) => void = ignoreAnswer;

	constructor(pane: uint32) { this.pane = pane; }
}

// This server's side of its holder: every terminal it opens runs there, so its programs outlive it.
export class HolderLink {
	readonly conn: Connection;
	readonly log: (line: string) => void;
	readonly path: string;
	decoder: HolderDecoder = HolderDecoder.create();
	welcome: WelcomePayload | null = null;
	terms: Map<uint32, HeldTerm> = new Map();
	waiting: Map<uint32, Waiting> = new Map();
	spawning: Spawning[] = [];
	asking: Asking[] = [];
	abandoned: Set<uint32> = new Set();
	answerMs: int32 = ANSWER_MS;
	silent: boolean = false;
	leaving: boolean = false;
	closed: boolean = false;
	relinking: boolean = false;
	welcomed: (failure: string | null) => void = ignoreFailure;
	ended: (ended: boolean) => void = ignoreEnd;
	relink: ((why: string) => void) | null = null;
	gone: ((panes: uint32[]) => void) | null = null;

	constructor(conn: Connection, log: (line: string) => void, path: string) {
		this.conn = conn;
		this.log = log;
		this.path = path;
	}
}

// A holder that was sent the hello. `met` is null once its welcome and every
// tail are in, or says why it was not met.
export interface Greeting {
	link: HolderLink;
	met: Promise<string | null>;
}

export function greet(
	this typeof HolderLink,
	conn: Connection,
	log: (line: string) => void,
	path: string,
): Greeting {
	const link = new HolderLink(conn, log, path);
	const met = new Promise<string | null>((resolve: (failure: string | null) => void): void => {
		link.welcomed = resolve;
	});
	conn.start(
		(chunk: uint8[]): void => { link.received(chunk); },
		(why: CloseReason): void => { link.closedBy(why); },
	);
	if (!conn.send(encodeHello({ version: HOLDER_VERSION }))) {
		link.answer("the hello to the holder was not sent");
	}
	return { link: link, met: met };
}

export async function answersWithin(this g: Greeting, ms: int32): Promise<boolean> {
	return await new Promise<boolean>((resolve: (answered: boolean) => void): void => {
		const timer = setTimeout((): void => { resolve(false); }, ms);
		g.met.then((failed: string | null): void => {
			clearTimeout(timer);
			resolve(true);
		});
	});
}

export async function open(
	this typeof HolderLink,
	conn: Connection,
	log: (line: string) => void,
	path: string,
	welcomeMs: int32 = WELCOME_MS,
): Promise<Result<HolderLink, string>> {
	const greeting = HolderLink.greet(conn, log, path);
	const link = greeting.link;
	const timer = setTimeout((): void => {
		link.answer(`the holder sent no welcome within ${welcomeMs} ms`);
	}, welcomeMs);
	const failed = await greeting.met;
	clearTimeout(timer);
	if (failed !== null) {
		conn.close();
		return Result.err(failed);
	}
	return Result.ok(link);
}

// A holder can stop without closing its link, such as one another process
// suspended: what waits on it is let go, and nothing asks it again until it
// sends something.
function fallSilent(this link: HolderLink): void {
	if (link.silent) { return; }
	link.silent = true;
	link.log(
		`haro server: the holder at ${link.path} (pid ${link.welcome?.pid ?? 0}) ` +
			`did not answer within ${link.answerMs} ms; its panes wait until it does`,
	);
}

function answer(this link: HolderLink, failure: string | null): void {
	const welcomed = link.welcomed;
	link.welcomed = ignoreFailure;
	welcomed(failure);
}

function received(this link: HolderLink, chunk: uint8[]): void {
	if (link.closed) { return; }
	const frames = link.decoder.push(chunk);
	if (!frames.ok) {
		link.log(`haro server: the holder sent a broken frame: ${frames.error.toString()}`);
		link.conn.close();
		return;
	}
	if (link.silent && frames.value.length > 0) {
		link.silent = false;
		link.log(`haro server: the holder at ${link.path} answers again`);
	}
	for (const frame of frames.value) {
		if (link.closed) { return; }
		link.frame(frame);
	}
}

function welcomedWith(this link: HolderLink, f: HolderFrame): void {
	if (f.kind != KIND_WELCOME) {
		link.answer(`the holder began with frame ${f.kind}, not a welcome`);
		return;
	}
	const w = parseWelcomePayload(f.payload);
	if (!w.ok) {
		link.answer(`the holder's welcome: ${w.error}`);
		return;
	}
	link.welcome = w.value;
	for (const held of w.value.panes) {
		link.waiting.set(held.id, new Waiting(held.cols, held.rows, held.exit));
	}
	if (w.value.panes.length == 0) { link.answer(null); }
}

function output(this link: HolderLink, pane: uint32, bytes: uint8[]): void {
	const term = link.terms.get(pane) ?? null;
	if (term !== null) {
		term.output(bytes);
	} else {
		link.waiting.get(pane)?.bytes.append(bytes);
	}
}

function tail(this link: HolderLink, pane: uint32, bytes: uint8[]): void {
	const waiting = link.waiting.get(pane) ?? null;
	if (waiting === null || waiting.tailed) { return; }
	waiting.bytes.append(bytes);
	waiting.tailed = true;
	const all = [...link.waiting.values()];
	if (all.every((w: Waiting): boolean => w.tailed)) { link.answer(null); }
}

function exitIn(payload: uint8[]): HeldExit {
	const exited = parseExitedPayload(payload);
	return exited.ok ? exited.value.exit : { code: null, signal: null };
}

function exited(this link: HolderLink, pane: uint32, exit: HeldExit): void {
	const term = link.terms.get(pane) ?? null;
	if (term === null) {
		const waiting = link.waiting.get(pane) ?? null;
		if (waiting !== null) { waiting.exit = exit; }
		return;
	}
	link.releaseHeld(pane);
	term.exited(exit);
}

function foregroundIs(
	this link: HolderLink,
	pane: uint32,
	payload: uint8[],
): void {
	const at = link.asking.findIndex((a: Asking): boolean => a.pane == pane);
	if (at < 0) { return; }
	const asked = link.asking[at];
	link.asking.splice(at, 1);
	const got = parseForegroundIsPayload(payload);
	asked.resolve(got.ok ? got.value : null);
}

function spawnRefusal(payload: uint8[]): string {
	const failed = parseSpawnFailedPayload(payload);
	return failed.ok ? failed.value.error :
		`the holder's refusal: ${failed.error}`;
}

function frame(this link: HolderLink, f: HolderFrame): void {
	if (link.welcome === null) {
		link.welcomedWith(f);
		return;
	}
	const pane = f.pane;
	match (f.kind) {
		KIND_OUTPUT => { link.output(pane, f.payload); },
		KIND_SPAWNED => { link.spawned(pane, null); },
		KIND_SPAWN_FAILED => { link.spawned(pane, spawnRefusal(f.payload)); },
		KIND_EXITED => { link.exited(pane, exitIn(f.payload)); },
		KIND_FOREGROUND_IS => { link.foregroundIs(pane, f.payload); },
		KIND_TAIL => { link.tail(pane, f.payload); },
		KIND_BYE => {},
		_ => {
			link.log(
				`haro server: the holder sent frame ${f.kind}, which a server never takes`,
			);
		},
	}
}

// Whether new terminals go to this holder: one of this build and login that is not draining.
export function current(this link: HolderLink): boolean {
	const w = link.welcome;
	return w !== null && w.build == HARO_BUILD && !w.draining &&
		!anotherLogin(w.login ?? 0, loginSession());
}

export function drain(this link: HolderLink): void {
	const _sent = link.conn.send(encodeDrain());
}

// The pane takes over a terminal the holder already ran: what it printed since the holder's cutoff,
// and its exit if it ended meanwhile. Null when the holder runs no such terminal.
export function adoptTerm(this link: HolderLink, pane: uint32, term: HeldTerm): Waiting | null {
	if (link.closed) { return null; }
	const waiting = link.waiting.get(pane) ?? null;
	if (waiting === null) { return null; }
	link.waiting.delete(pane);
	if (waiting.exit === null) {
		link.terms.set(pane, term);
	} else {
		const _released = link.conn.send(encodeRelease(pane));
	}
	return waiting;
}

// Output for a pane id belongs to the program the last SPAWNED named: bytes still in flight from one
// released before it are dropped.
function spawned(this link: HolderLink, pane: uint32, failure: string | null): void {
	if (link.abandoned.delete(pane)) {
		if (failure === null) { link.endHeldTerm(pane); }
		return;
	}
	const at = link.spawning.findIndex((s: Spawning): boolean => s.pane == pane);
	if (at < 0) { return; }
	const s = link.spawning[at];
	link.spawning.splice(at, 1);
	if (failure === null) { link.terms.set(pane, s.term); }
	s.resolve(failure === null ? Result.ok(link) : Result.err(failure));
}

export function failSpawns(this link: HolderLink): void {
	link.relinking = false;
	const spawning = link.spawning;
	link.spawning = [];
	for (const s of spawning) { s.resolve(Result.err(HOLDER_GONE)); }
}

// The programs `lost` was starting: this link's holder runs one already when the request reached it,
// and is asked for it otherwise.
export function takeSpawns(this link: HolderLink, lost: HolderLink): void {
	lost.relinking = false;
	const spawning = lost.spawning;
	lost.spawning = [];
	for (const s of spawning) {
		const running = link.adoptTerm(s.pane, s.term);
		if (running === null) {
			link.request(s);
			continue;
		}
		s.resolve(Result.ok(link));
		if (running.bytes.length > 0) { s.term.output(running.bytes); }
		const exit = running.exit;
		if (exit !== null) { s.term.exited(exit); }
	}
}

// The holder closing its end, or refusing a write, means it is gone, and every program it ran with it. Only
// this server's own failure (a broken frame it cut, a backlog) leaves a holder that may still be there: it is
// linked again, its programs untouched.
function closedBy(this link: HolderLink, why: CloseReason): void {
	if (link.closed) { return; }
	link.closed = true;
	link.answer(`the holder closed the link before its welcome: ${why.toString()}`);
	const asking = link.asking;
	link.asking = [];
	for (const a of asking) { a.resolve(null); }
	const terms = [...link.terms.values()];
	const running = [
		...link.terms.keys(),
		...link.spawning.map((s: Spawning): uint32 => s.pane),
	];
	link.terms.clear();
	const leaving = link.leaving;
	const relink = link.relink;
	link.relink = null;
	const ours = why == CloseReason.Closed || why == CloseReason.Backlogged;
	link.relinking = !leaving && link.welcome !== null && ours && relink !== null;
	if (!link.relinking) { link.failSpawns(); }
	if (link.relinking && relink !== null) {
		relink(`the link to the holder closed: ${why.toString()}`);
	} else if (!leaving) {
		if (terms.length > 0) {
			link.log(`haro server: the holder at ${link.path} is gone (${why.toString()}), so its ${terms.length} pane(s) end`);
		}
		for (const term of terms) { term.exited({ code: 128 + SIGKILL_NUMBER, signal: SIGKILL_NUMBER }); }
		link.gone?.(running);
	}
	const ended = link.ended;
	link.ended = ignoreEnd;
	ended(true);
}

// Ok names the link the program runs behind: another one when this one was lost and taken back meanwhile.
export async function spawn(
	this link: HolderLink,
	pane: uint32,
	spec: SpawnPayload,
	term: HeldTerm,
): Promise<Result<HolderLink, string>> {
	if (link.leaving) { return Result.err(HOLDER_GONE); }
	const s = new Spawning(pane, spec, term);
	const done = new Promise<Result<HolderLink, string>>(
		(resolve: (started: Result<HolderLink, string>) => void): void => { s.resolve = resolve; },
	);
	link.request(s);
	return await done;
}

function request(this link: HolderLink, s: Spawning): void {
	link.abandoned.delete(s.pane);
	link.spawning.push(s);
	if (link.conn.send(encodeSpawn(s.pane, s.spec))) {
		setTimeout((): void => { link.abandon(s); }, link.answerMs);
		return;
	}
	if (link.relinking) { return; }
	link.spawning = link.spawning.filter((other: Spawning): boolean => other !== s);
	s.resolve(Result.err(HOLDER_GONE));
}

function abandon(this link: HolderLink, s: Spawning): void {
	if (link.closed || !link.spawning.includes(s)) { return; }
	link.spawning = link.spawning.filter((other: Spawning): boolean => other !== s);
	link.abandoned.add(s.pane);
	link.fallSilent();
	s.resolve(Result.err(HOLDER_SILENT));
}

export function input(this link: HolderLink, pane: uint32, bytes: Readonly<Span<uint8>>): boolean {
	return link.conn.send(encodeInput(pane, bytes));
}

export function resizeHeld(this link: HolderLink, pane: uint32, size: ResizePayload): void {
	const _sent = link.conn.send(encodeResize(pane, size));
}

export function signal(this link: HolderLink, pane: uint32, sig: int32): void {
	const _sent = link.conn.send(encodeSignal(pane, { signal: sig }));
}

export function releaseHeld(this link: HolderLink, pane: uint32): void {
	link.terms.delete(pane);
	const _sent = link.conn.send(encodeRelease(pane));
}

export function endHeldTerm(this link: HolderLink, pane: uint32): void {
	link.signal(pane, SIGKILL_NUMBER);
	link.releaseHeld(pane);
}

export async function askForeground(this link: HolderLink, pane: uint32): Promise<ForegroundIsPayload | null> {
	if (link.closed || link.silent) { return null; }
	const a = new Asking(pane);
	const answered = new Promise<ForegroundIsPayload | null>((resolve: (answer: ForegroundIsPayload | null) => void): void => {
		a.resolve = resolve;
	});
	link.asking.push(a);
	if (!link.conn.send(encodeForeground(pane))) {
		link.asking = link.asking.filter((other: Asking): boolean => other !== a);
		return null;
	}
	const timer = setTimeout((): void => {
		link.asking = link.asking.filter((other: Asking): boolean => other !== a);
		link.fallSilent();
		a.resolve(null);
	}, link.answerMs);
	const answer = await answered;
	clearTimeout(timer);
	return answer;
}

// Shutdown: the holder ends every program and exits. Returns once it let go of the link, or after BYE_MS.
export async function goodbye(this link: HolderLink, mode: GoodbyeMode): Promise<void> {
	if (link.closed || link.leaving) { return; }
	link.leaving = true;
	const ended = new Promise<boolean>((resolve: (ended: boolean) => void): void => { link.ended = resolve; });
	if (!link.conn.send(encodeGoodbye({ mode: mode }))) {
		link.conn.close();
		return;
	}
	const timer = setTimeout((): void => {
		link.log(`haro server: the holder did not let go within ${BYE_MS} ms of the goodbye`);
		link.conn.close();
	}, BYE_MS);
	const _ended = await ended;
	clearTimeout(timer);
}

// A holder this server lost and could not link back to still ends its programs on a shutdown: the
// goodbye needs no inventory, so its welcome is never read.
export async function shutDownAt(path: string): Promise<void> {
	const dialed = await connectToUnix(path, HOLDER_DIAL_MS);
	if (!dialed.ok) { return; }
	const conn = dialed.value;
	const ended = new Promise<boolean>((resolve: (ended: boolean) => void): void => {
		conn.start((chunk: uint8[]): void => {}, (why: CloseReason): void => { resolve(true); });
	});
	if (!conn.send(encodeHello({ version: HOLDER_VERSION })) || !conn.send(encodeGoodbye({ mode: GoodbyeMode.Shutdown }))) {
		conn.close();
		return;
	}
	const timer = setTimeout((): void => { conn.close(); }, BYE_MS);
	const _ended = await ended;
	clearTimeout(timer);
}
