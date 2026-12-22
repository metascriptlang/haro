import { HeldPty, OutputSink } from "../../pty/heldPty";
import { encodeExited, encodeOutput } from "../holderProtocol";
import { Holder, toCore } from "./state";
import { heldExit } from "./terminal";

export const BACKLOG_BYTES: int64 = 8 * 1024 * 1024;
const PUMP_BUDGET_BYTES: int32 = 1024 * 1024;

class Budget {
	used: int32 = 0;
}

function sinkFor(
	this h: Holder,
	pane: HeldPty,
	budget: Budget,
): OutputSink | null {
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
		behind: (): boolean =>
			!conn.isOpen() ||
			conn.queued() > BACKLOG_BYTES ||
			budget.used >= PUMP_BUDGET_BYTES,
		output: (bytes: uint8[]): void => {
			budget.used += bytes.length;
			const _queued = conn.send(encodeOutput(id, bytes));
		},
	};
}

// Reads every terminal, core or not, so programs never stall on a full PTY; a
// core that falls behind slows its programs, as a PTY nobody reads would.
export function pumpAll(this h: Holder): void {
	if (h.stopping) { return; }
	const core = h.core;
	let again = false;
	for (const pane of h.panes) {
		if (pane.drained()) { continue; }
		const budget = new Budget();
		const _read = pane.pump(h.sinkFor(pane, budget));
		if (pane.drained()) {
			h.toCore(
				encodeExited(pane.id, {
					exit: heldExit(pane) ?? { code: null, signal: null },
				}),
			);
		} else if (budget.used >= PUMP_BUDGET_BYTES) {
			again = true;
		}
	}
	if (again || h.core !== core) { h.pumpSoon(); }
}

export function pumpSoon(this h: Holder): void {
	if (h.pumpQueued || h.stopping) { return; }
	h.pumpQueued = true;
	setTimeout((): void => {
		h.pumpQueued = false;
		h.pumpAll();
	}, 0);
}
