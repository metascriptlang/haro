import { PaneId } from "../../workspace/tree";
import { holding, release, wake as wakePanes } from "../paneHost";
import { sentUpTo } from "../trace";
import { Client, live } from "./client";
import { Server, hostOf } from "./server";

const FLOW_BYTES: int64 = 256 * 1024;
const STALL_MS: float64 = 250;

export function kick(this s: Server): void {
	if (s.stopping) { return; }
	s.hostOf().wakePanes();
}

export function room(this s: Server, pane: PaneId): boolean {
	const now = performance.now();
	let backed = false;
	for (const c of s.clients) {
		if (!c.live(pane) || c.conn.stalled(now, STALL_MS)) { continue; }
		if (c.conn.queuedFor(pane as int32) < FLOW_BYTES) { return true; }
		backed = true;
	}
	if (backed) { s.recheckAfterStall(); }
	return !backed;
}

function recheckAfterStall(this s: Server): void {
	if (s.recheckQueued) { return; }
	s.recheckQueued = true;
	setTimeout((): void => {
		s.recheckQueued = false;
		s.releaseHeld();
	}, STALL_MS);
}

export function releaseHeld(this s: Server): void {
	const host = s.host;
	if (host !== null && !s.stopping && host.holding()) { host.release(); }
}

export function sentOn(this s: Server, c: Client, total: int64): void {
	const trace = s.trace;
	if (trace !== null && trace.followed === c.conn) { trace.sentUpTo(total); }
	s.releaseHeld();
}
