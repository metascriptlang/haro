import { encodeHex } from "std/core/encoding";
import { randomOctets } from "std/crypto/pure/random";
import { HeldPty } from "../../pty/heldPty";
import { HolderDecoder, PreviousMode, create } from "../holderProtocol";
import { Connection, Listener } from "../transport";
import { serverWakeClose } from "../wake.h";

when (windows) {
	@include("windows.h");

	extern function GetCurrentProcessId(): uint32;

	function processId(): uint32 { return GetCurrentProcessId(); }
} else {
	@include("unistd.h");

	extern function getpid(): int32;

	function processId(): uint32 { return getpid() as uint32; }
}

export interface HolderSetup {
	socket: string;
	build: string;
	graceMs: int32;
	launchCore: () => void;
	log: (line: string) => void;
}

export class Link {
	readonly conn: Connection;
	decoder: HolderDecoder = HolderDecoder.create();
	generation: int32 = 0;
	done: boolean = false;

	constructor(conn: Connection) {
		this.conn = conn;
	}
}

function settle(code: int32): void {}

// Owns the terminals of whichever server ("core") is attached, one core at a
// time, and keeps them running while that core restarts.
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
		this.instance = randomOctets(8).encodeHex();
		this.pid = processId();
		this.coreLeftAt = performance.now();
		this.finished = new Promise<int32>(
			(resolve: (code: int32) => void): void => { this.resolve = resolve; },
		);
	}
}

export function log(this h: Holder, line: string): void {
	h.setup.log(`haro holder: ${line}`);
}

export function refuse(this h: Holder, link: Link, why: string): void {
	h.log(why);
	link.done = true;
	link.conn.close();
}

export function paneOf(this h: Holder, id: uint32): HeldPty | null {
	for (const pane of h.panes) {
		if (pane.id == id) { return pane; }
	}
	return null;
}

export function toCore(this h: Holder, frame: uint8[]): void {
	const core = h.core;
	if (core !== null) { const _queued = core.conn.send(frame); }
}

// A handover lets the leaving core's queue deliver (BYE last); any other end
// cuts it off.
export function coreGone(this h: Holder, how: PreviousMode): void {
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

export function exitIfDrained(this h: Holder): void {
	if (h.draining && h.panes.length == 0) { h.stop(); }
}
