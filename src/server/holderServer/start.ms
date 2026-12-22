@compile("../wake.c");

import { ptySetWake } from "../../pty/nativePty.h";
import { CloseReason, Connection, listenUnix } from "../transport";
import { serverWake, serverWakeOpen } from "../wake.h";
import { pumpAll } from "./pump";
import { accepted } from "./session";
import { Holder, HolderSetup, log, stop } from "./state";

export const GRACE_MS: int32 = 3000;
const WAKE_READ_BYTES: int32 = 64;
const SUPERVISE_TICK_MS: int32 = 100;
const RESTART_WINDOW_MS: float64 = 300000;
const MAX_BACKOFF_MS: float64 = 60000;
const MAX_BACKOFF_DOUBLINGS: int32 = 6;

// Starts a core when the last one left and none came back within the grace
// period, backing off while starts keep failing; exits once it holds no
// terminal and no core.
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
		h.restarts = h.restarts.filter(
			(at: float64): boolean => now - at < RESTART_WINDOW_MS,
		);
		const doublings = Math.min(h.restarts.length, MAX_BACKOFF_DOUBLINGS);
		const backoff = Math.min(
			grace * ((1 << doublings) as float64),
			MAX_BACKOFF_MS,
		);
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
	wake.start(
		(chunk: uint8[]): void => { h.pumpAll(); },
		(why: CloseReason): void => {
			if (!h.stopping) { h.log(`the pty wake closed: ${why.toString()}`); }
		},
	);
	ptySetWake(serverWake);
	return true;
}

export function start(
	this typeof Holder,
	setup: HolderSetup,
): Result<Holder, string> {
	const h = new Holder(setup);
	const listening = listenUnix(setup.socket, {
		accepted: (conn: Connection): void => { h.accepted(conn); },
		failed: (): void => {
			h.log("the socket stopped accepting");
			h.stop(1);
		},
	});
	if (!listening.ok) {
		return Result.err(`${setup.socket}: ${listening.error.toString()}`);
	}
	h.listener = listening.value;
	if (!h.openWake()) {
		h.stop(1);
		return Result.err("the pty wake did not open");
	}
	const _supervising = h.supervise();
	h.log(`holding terminals at ${setup.socket}`);
	return Result.ok(h);
}
