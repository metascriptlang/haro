import { closeAll, endHeld, handover } from "../paneHost";
import { MessageKind, pausesInput } from "../protocol";
import { save } from "../trace";
import { serverWakeClose } from "../wake.h";
import { Client } from "./client";
import { sendTo } from "./delivery";
import { keepNow } from "./keep";
import { Server, log } from "./server";

when (!windows) {
	import { releaseCoreLock } from "../core";
}

const FLUSH_ON_EXIT_MS: int32 = 2000;
const PAUSE_MS: float64 = 2000;

export function stop(this s: Server, code: int32): void {
	if (s.stopping) { return; }
	s.stopping = true;
	const _stopped = s.shutdown(code);
}

async function shutdown(this s: Server, code: int32): Promise<void> {
	for (const l of s.listeners) { l.close(); }
	s.listeners = [];
	for (const c of s.admitting) { c.close(); }
	s.admitting = [];
	serverWakeClose();
	s.wake?.close();
	const keeping = s.keeping;
	if (keeping !== null) {
		clearTimeout(keeping);
		s.keeping = null;
		s.keepNow();
	}
	const host = s.host;
	if (host !== null) {
		if (s.restarting) {
			await host.handover();
		} else {
			await host.endHeld();
		}
		await host.closeAll();
	}
	when (!windows) { releaseCoreLock(); }
	for (const c of s.clients) { c.conn.finish(); }
	const deadline = Date.now() + FLUSH_ON_EXIT_MS;
	while (s.clients.length > 0 && Date.now() < deadline) { await sleepAsync(5); }
	for (const c of s.clients) { c.conn.close(); }
	s.trace?.save();
	s.resolve(code);
}

// Not a queued job: a job stuck on a holder must not keep the restart, its
// remedy, from running. A stop that arrives during the pause wins, and ends the
// programs as a stop does.
export async function restartAfterPause(this s: Server): Promise<void> {
	if (s.pausing || s.stopping) { return; }
	s.pausing = true;
	await s.pauseInput();
	s.restarting = true;
	s.stop(0);
}

// Each window that can pause answers behind every keystroke it sent before, and
// those keystrokes reach their programs before the holders are told to hand
// over; what it types next waits in the window for the next server. A window
// that does not answer within PAUSE_MS is not waited for.
async function pauseInput(this s: Server): Promise<void> {
	const pausing = s.clients.filter(
		(c: Client): boolean =>
			c.attached && pausesInput(c.version) && c.conn.isOpen(),
	);
	for (const c of pausing) {
		c.pausing = true;
		s.sendTo(c, { kind: MessageKind.Pause });
	}
	const deadline = performance.now() + PAUSE_MS;
	const waiting = (): boolean =>
		pausing.some((c: Client): boolean => c.pausing && c.conn.isOpen());
	while (waiting() && performance.now() < deadline) {
		await sleepAsync(5);
	}
	if (waiting()) {
		s.log(
			`a window did not answer the pause within ${PAUSE_MS} ms; ` +
				"what it typed since may be lost",
		);
	}
}
