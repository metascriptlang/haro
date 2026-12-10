@compile("./wake.c");

import { randomOctets } from "std/crypto/pure/random";
import { ptySetWake } from "../pty/nativePty.h";
import { NativePty, foregroundGroup, open } from "../pty/pty";
import { HeldPty, OutputSink, childPid } from "../pty/heldPty";
import {
	GoodbyeMode,
	HOLDER_VERSION,
	HeldExit,
	HeldPane,
	HolderDecoder,
	HolderFrame,
	KIND_DRAIN,
	KIND_FOREGROUND,
	KIND_GOODBYE,
	KIND_HELLO,
	KIND_INPUT,
	KIND_RELEASE,
	KIND_RESIZE,
	KIND_SIGNAL,
	KIND_SPAWN,
	PreviousMode,
	SpawnPayload,
	checkHelloVersion,
	create,
	encodeBye,
	encodeExited,
	encodeForegroundIs,
	encodeOutput,
	encodeSpawnFailed,
	encodeSpawned,
	encodeTail,
	encodeWelcome,
	parseGoodbyePayload,
	parseHelloPayload,
	parseResizePayload,
	parseSignalPayload,
	parseSpawnPayload,
	push,
} from "./holderProtocol";
import { CloseReason, Connection, Listener, listenUnix } from "./transport";
import { serverWake, serverWakeClose, serverWakeOpen } from "./wake.h";

when (windows) {
	@include("windows.h");

	extern function GetCurrentProcessId(): uint32;

	function processId(): uint32 { return GetCurrentProcessId(); }
} else {
	@include("unistd.h");
	@include("signal.h");

	extern function getpid(): int32;
	extern function kill(pid: int32, sig: int32): int32;
	extern const SIGKILL: int32 from "SIGKILL";

	function processId(): uint32 { return getpid() as uint32; }
}

export const BACKLOG_BYTES: int64 = 8 * 1024 * 1024;
export const GRACE_MS: int32 = 3000;
const PUMP_BUDGET_BYTES: int32 = 1024 * 1024;
const WAKE_READ_BYTES: int32 = 64;
const SUPERVISE_TICK_MS: int32 = 100;
const RESTART_WINDOW_MS: float64 = 300000;
const MAX_BACKOFF_MS: float64 = 60000;
const MAX_BACKOFF_DOUBLINGS: int32 = 6;
const SHUTDOWN_FLUSH_MS: int32 = 5000;
const FLUSH_POLL_MS: int32 = 5;

export interface HolderSetup {
	socket: string;
	build: string;
	graceMs: int32;
	launchCore: () => void;
	log: (line: string) => void;
}

class Link {
	readonly conn: Connection;
	decoder: HolderDecoder = HolderDecoder.create();
	generation: int32 = 0;
	done: boolean = false;

	constructor(conn: Connection) { this.conn = conn; }
}

class Budget { used: int32 = 0; }

function settle(code: int32): void {}

// Owns the terminals of whichever server ("core") is attached, one core at a time, and keeps them running
// while that core restarts.
export class Holder {
	readonly setup: HolderSetup;
	readonly instance: string;
	readonly pid: uint32;
	panes: HeldPty[] = [];
	core: Link | null = null;
	links: Link[] = [];
	generation: int32 = 0;
	previous: PreviousMode = PreviousMode.None;
	coreLeftAt: float64;
	restarts: float64[] = [];
	draining: boolean = false;
	keeping: boolean = false;
	stopping: boolean = false;
	stopped: boolean = false;
	pumpQueued: boolean = false;
	listener: Listener | null = null;
	wake: Connection | null = null;
	resolve: (code: int32) => void = settle;
	readonly finished: Promise<int32>;

	constructor(setup: HolderSetup) {
		this.setup = setup;
		this.instance = hex(randomOctets(8));
		this.pid = processId();
		this.coreLeftAt = performance.now();
		this.finished = new Promise<int32>((resolve: (code: int32) => void): void => {
			this.resolve = resolve;
		});
	}
}

function hex(bytes: uint8[]): string {
	const digits = "0123456789abcdef";
	let out = "";
	for (const b of bytes) {
		out += digits[(b >> 4) as int32];
		out += digits[(b & 0xf) as int32];
	}
	return out;
}

function log(this h: Holder, line: string): void {
	h.setup.log(`haro holder: ${line}`);
}

function paneOf(this h: Holder, id: uint32): HeldPty | null {
	for (const pane of h.panes) {
		if (pane.id == id) { return pane; }
	}
	return null;
}

function heldExit(pane: HeldPty): HeldExit | null {
	const exit = pane.exit();
	if (exit === null) { return null; }
	const signal = exit.signal;
	return { code: exit.code, signal: signal === null || signal == 0 ? null : signal };
}

function toCore(this h: Holder, frame: uint8[]): void {
	const core = h.core;
	if (core !== null) { const _queued = core.conn.send(frame); }
}

// Its program and, when another job holds the terminal, that job too; never a program already reaped.
function signalTerminal(pane: HeldPty, sig: int32): void {
	if (pane.exit() !== null) { return; }
	when (windows) {
		pane.signal(sig);
	} else {
		const pid = pane.pid() as int32;
		if (pid <= 0) { return; }
		const _own = kill(-pid, sig);
		const group = pane.native.foregroundGroup();
		if (group > 0 && group != pid) { const _job = kill(-group, sig); }
	}
}

// A handover lets the leaving core's queue deliver (BYE last); any other end cuts it off.
function coreGone(this h: Holder, how: PreviousMode): void {
	const core = h.core;
	if (core === null) { return; }
	h.core = null;
	core.done = true;
	if (how == PreviousMode.Handover) {
		core.conn.finish();
	} else {
		core.conn.close();
	}
	h.previous = how;
	h.coreLeftAt = performance.now();
}

export function stop(this h: Holder, code: int32 = 0): void {
	if (h.stopped) { return; }
	h.stopped = true;
	h.stopping = true;
	h.listener?.close();
	serverWakeClose();
	h.wake?.close();
	h.core = null;
	for (const link of h.links) { link.conn.close(); }
	h.links = [];
	for (const pane of h.panes) { pane.close(); }
	h.panes = [];
	h.resolve(code);
}

function exitIfDrained(this h: Holder): void {
	if (h.draining && h.panes.length == 0) { h.stop(); }
}

function sinkFor(this h: Holder, pane: HeldPty, budget: Budget): OutputSink | null {
	const core = h.core;
	if (core === null) {
		if (h.keeping) { return null; }
		return {
			behind: (): boolean => budget.used >= PUMP_BUDGET_BYTES,
			output: (bytes: uint8[]): void => { budget.used += bytes.length; },
		};
	}
	const conn = core.conn;
	const id = pane.id;
	return {
		behind: (): boolean => !conn.isOpen() || conn.queued() > BACKLOG_BYTES ||
			budget.used >= PUMP_BUDGET_BYTES,
		output: (bytes: uint8[]): void => {
			budget.used += bytes.length;
			const _queued = conn.send(encodeOutput(id, bytes));
		},
	};
}

// Reads every terminal, core or not, so programs never stall on a full PTY; a core that falls behind
// slows its programs, as a PTY nobody reads would.
function pumpAll(this h: Holder): void {
	if (h.stopping) { return; }
	const core = h.core;
	let again = false;
	for (const pane of h.panes) {
		if (pane.drained()) { continue; }
		const budget = new Budget();
		const _read = pane.pump(h.sinkFor(pane, budget));
		if (pane.drained()) {
			h.toCore(encodeExited(pane.id, { exit: heldExit(pane) ?? { code: null, signal: null } }));
		} else if (budget.used >= PUMP_BUDGET_BYTES) {
			again = true;
		}
	}
	if (again || h.core !== core) { h.pumpSoon(); }
}

function pumpSoon(this h: Holder): void {
	if (h.pumpQueued || h.stopping) { return; }
	h.pumpQueued = true;
	setTimeout((): void => {
		h.pumpQueued = false;
		h.pumpAll();
	}, 0);
}

function accepted(this h: Holder, conn: Connection): void {
	if (h.stopping) {
		conn.close();
		return;
	}
	const link = new Link(conn);
	h.links.push(link);
	conn.start(
		(chunk: uint8[]): void => { h.received(link, chunk); },
		(why: CloseReason): void => { h.closed(link, why); },
	);
}

function closed(this h: Holder, link: Link, why: CloseReason): void {
	h.links = h.links.filter((l: Link): boolean => l !== link);
	if (h.core !== link) { return; }
	h.log(`core ${link.generation} gone: ${why.toString()}`);
	h.coreGone(PreviousMode.Crash);
}

function received(this h: Holder, link: Link, chunk: uint8[]): void {
	if (link.done || h.stopping) { return; }
	const frames = link.decoder.push(chunk);
	if (!frames.ok) {
		h.log(`core ${link.generation}: ${frames.error.toString()}`);
		link.done = true;
		link.conn.close();
		return;
	}
	for (const frame of frames.value) {
		if (link.done || h.stopping || !link.conn.isOpen()) { return; }
		if (link.generation == 0) {
			h.hello(link, frame);
		} else if (h.core === link) {
			h.command(link, frame);
		} else {
			return;
		}
	}
}

function refuse(this h: Holder, link: Link, why: string): void {
	h.log(why);
	link.done = true;
	link.conn.close();
}

function hello(this h: Holder, link: Link, frame: HolderFrame): void {
	if (frame.kind != KIND_HELLO) {
		h.refuse(link, `a connection began with frame ${frame.kind}, not a hello`);
		return;
	}
	const parsed = parseHelloPayload(frame.payload);
	if (!parsed.ok) {
		h.refuse(link, `hello: ${parsed.error}`);
		return;
	}
	const checked = checkHelloVersion(parsed.value);
	if (!checked.ok) {
		h.refuse(link, `hello: ${checked.error}`);
		return;
	}
	if (h.core !== null) { h.coreGone(PreviousMode.Crash); }
	h.generation += 1;
	link.generation = h.generation;
	const ordered = [...h.panes];
	ordered.sort((a: HeldPty, b: HeldPty): number => (a.id as number) - (b.id as number));
	const inventory: HeldPane[] = ordered.map((pane: HeldPty): HeldPane => ({
		id: pane.id,
		pid: pane.pid(),
		cols: pane.cols(),
		rows: pane.rows(),
		exit: heldExit(pane),
	}));
	h.core = link;
	h.toCore(encodeWelcome({
		version: HOLDER_VERSION,
		instance: h.instance,
		pid: h.pid,
		build: h.setup.build,
		draining: h.draining,
		previous: h.previous,
		panes: inventory,
	}));
	for (const pane of ordered) {
		h.toCore(encodeTail(pane.id, pane.tail()));
		pane.adopted();
	}
	h.keeping = false;
	link.conn.watchSent((total: int64): void => { h.pumpAll(); });
	h.pumpAll();
}

function command(this h: Holder, link: Link, frame: HolderFrame): void {
	const id = frame.pane;
	match (frame.kind) {
		KIND_SPAWN => {
			const spec = parseSpawnPayload(frame.payload);
			if (!spec.ok) {
				h.refuse(link, `spawn ${id}: ${spec.error}`);
				return;
			}
			h.spawn(id, spec.value);
		},
		KIND_INPUT => {
			const pane = h.paneOf(id);
			if (pane === null) { return; }
			const wrote = pane.write(frame.payload);
			if (!wrote.ok && pane.exit() === null) {
				h.log(`input to ${id}: ${wrote.error.toString()}`);
			}
		},
		KIND_RESIZE => {
			const size = parseResizePayload(frame.payload);
			if (!size.ok) {
				h.refuse(link, `resize ${id}: ${size.error}`);
				return;
			}
			const pane = h.paneOf(id);
			if (pane === null) { return; }
			const s = size.value;
			const resized = pane.resize(s.cols, s.rows, s.cellWidth, s.cellHeight);
			if (!resized.ok) { h.log(`resize ${id}: ${resized.error.toString()}`); }
		},
		KIND_SIGNAL => {
			const sig = parseSignalPayload(frame.payload);
			if (!sig.ok) {
				h.refuse(link, `signal ${id}: ${sig.error}`);
				return;
			}
			const pane = h.paneOf(id);
			if (pane !== null) { signalTerminal(pane, sig.value.signal); }
		},
		KIND_FOREGROUND => {
			const pane = h.paneOf(id);
			const live = pane !== null && pane.exit() === null;
			h.toCore(encodeForegroundIs(id, {
				pgid: live ? pane.native.foregroundGroup() : -1,
				busy: live && pane.busy(),
				foreground: live ? pane.foreground() : "",
				unseen: live && pane.unseen(),
			}));
		},
		KIND_RELEASE => {
			const pane = h.paneOf(id);
			if (pane === null) { return; }
			h.panes = h.panes.filter((p: HeldPty): boolean => p.id != id);
			pane.close();
			h.exitIfDrained();
		},
		KIND_DRAIN => {
			h.draining = true;
			h.exitIfDrained();
		},
		KIND_GOODBYE => {
			const mode = parseGoodbyePayload(frame.payload);
			if (!mode.ok) {
				h.refuse(link, `goodbye: ${mode.error}`);
				return;
			}
			h.goodbye(link, mode.value.mode);
		},
		_ => {},
	}
}

function spawn(this h: Holder, id: uint32, spec: SpawnPayload): void {
	const held = h.paneOf(id);
	if (held !== null) {
		h.toCore(encodeSpawned(id, { pid: held.pid() }));
		return;
	}
	if (h.draining) {
		h.toCore(encodeSpawnFailed(id, {
			error: "holder is draining; start a terminal through the current core",
		}));
		return;
	}
	const opened = NativePty.open(
		spec.commandLine,
		spec.cols,
		spec.rows,
		spec.cwd,
		spec.cellWidth,
		spec.cellHeight,
		spec.shellScripts,
		spec.env,
	);
	if (!opened.ok) {
		const error = `cannot start ${spec.commandLine}: ${opened.error.toString()}`;
		h.log(`${id}: ${error}`);
		h.toCore(encodeSpawnFailed(id, { error: error }));
		return;
	}
	const native = opened.value;
	const pane = new HeldPty(native, id, native.childPid(), spec.cols, spec.rows);
	h.panes.push(pane);
	h.toCore(encodeSpawned(id, { pid: pane.pid() }));
}

// Handover: the core saved its screens up to here, so the next one replays only what follows, and
// none of it is dropped. Shutdown: the holder ends its programs and exits.
function goodbye(this h: Holder, link: Link, mode: GoodbyeMode): void {
	if (mode == GoodbyeMode.Shutdown) {
		h.stopping = true;
		for (const pane of h.panes) { signalTerminal(pane, killSignal()); }
		h.toCore(encodeBye());
		h.core = null;
		link.done = true;
		link.conn.finish();
		const _exiting = h.stopAfterFlush(link.conn);
		return;
	}
	for (const pane of h.panes) { pane.cutoff(); }
	h.keeping = true;
	h.toCore(encodeBye());
	h.coreGone(PreviousMode.Handover);
}

function killSignal(): int32 {
	when (windows) {
		return 9;
	} else {
		return SIGKILL;
	}
}

async function stopAfterFlush(this h: Holder, conn: Connection): Promise<void> {
	const deadline = Date.now() + SHUTDOWN_FLUSH_MS;
	while (conn.isOpen() && Date.now() < deadline) { await sleepAsync(FLUSH_POLL_MS); }
	h.stop();
}

// Starts a core when the last one left and none came back within the grace period, backing off
// while starts keep failing; exits once it holds no terminal and no core.
async function supervise(this h: Holder): Promise<void> {
	const grace = h.setup.graceMs as float64;
	const tick = Math.min(h.setup.graceMs, SUPERVISE_TICK_MS);
	while (!h.stopping) {
		await sleepAsync(tick);
		if (h.stopping || h.core !== null) { continue; }
		const now = performance.now();
		if (now - h.coreLeftAt < grace) { continue; }
		if (h.panes.length == 0) {
			h.stop();
			return;
		}
		h.restarts = h.restarts.filter((at: float64): boolean => now - at < RESTART_WINDOW_MS);
		const doublings = Math.min(h.restarts.length, MAX_BACKOFF_DOUBLINGS);
		const backoff = Math.min(grace * ((1 << doublings) as float64), MAX_BACKOFF_MS);
		const count = h.restarts.length;
		if (count > 0 && now - h.restarts[count - 1] < backoff) { continue; }
		h.restarts.push(now);
		h.coreLeftAt = now;
		h.setup.launchCore();
	}
}

function openWake(this h: Holder): boolean {
	const fd = serverWakeOpen();
	if (fd < 0) { return false; }
	const wake = new Connection(fd, WAKE_READ_BYTES);
	h.wake = wake;
	wake.start((chunk: uint8[]): void => { h.pumpAll(); }, (why: CloseReason): void => {
		if (!h.stopping) { h.log(`the pty wake closed: ${why.toString()}`); }
	});
	ptySetWake(serverWake);
	return true;
}

export function start(this typeof Holder, setup: HolderSetup): Result<Holder, string> {
	const h = new Holder(setup);
	const listening = listenUnix(setup.socket, {
		accepted: (conn: Connection): void => { h.accepted(conn); },
		failed: (): void => {
			h.log("the socket stopped accepting");
			h.stop(1);
		},
	});
	if (!listening.ok) { return Result.err(`${setup.socket}: ${listening.error.toString()}`); }
	h.listener = listening.value;
	if (!h.openWake()) {
		h.stop(1);
		return Result.err("the pty wake did not open");
	}
	const _supervising = h.supervise();
	h.log(`holding terminals at ${setup.socket}`);
	return Result.ok(h);
}
