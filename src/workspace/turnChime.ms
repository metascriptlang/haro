import { ProgramNeed, ProgramState } from "../vt/programStatus";
import { rootOf } from "./attention";
import { HostId, HostPane } from "./hosted";
import { PaneContext, empty } from "./paneContext";
import { PaneId } from "./tree";

const BURST_MS: float64 = 750;

function stateOf(context: PaneContext): ProgramState | null {
	return rootOf(context)?.state ?? null;
}

// When an agent's turn comes back to the person: it was working and now waits,
// failed or is done.
export class TurnChime {
	private stopped: HostPane[] = [];
	private rungAt: float64 | null = null;

	stoppedByKey(at: HostPane, context: PaneContext | null): void {
		if (context === null || stateOf(context) != ProgramState.Working) { return; }
		if (!this.stopped.some((p: HostPane): boolean => p == at)) {
			this.stopped.push(at);
		}
	}

	rings(
		host: HostId,
		before: PaneContext[],
		after: PaneContext[],
		nowMs: float64,
		on: boolean,
	): boolean {
		let returned = false;
		for (const next of after) {
			const known = before.find((c: PaneContext): boolean =>
				c.pane == next.pane);
			if (known === null) { continue; }
			const worked = stateOf(known) == ProgramState.Working;
			const now = stateOf(next);
			const at: HostPane = { host, pane: next.pane };
			if (now == ProgramState.Working) {
				if (!worked) {
					this.stopped = this.stopped.filter((p: HostPane): boolean =>
						!(p == at));
				}
			} else if (
				worked && now !== null &&
				!this.stopped.some((p: HostPane): boolean => p == at)
			) {
				returned = true;
			}
		}
		const rung = this.rungAt;
		if (!returned || !on || (rung !== null && nowMs - rung < BURST_MS)) {
			return false;
		}
		this.rungAt = nowMs;
		return true;
	}
}

const HERE = 0 as HostId;

function agent(pane: int32, state: ProgramState | null): PaneContext {
	const context = PaneContext.empty(pane as PaneId);
	return state === null ? context : { ...context, programs: [{
		id: "", state, need: ProgramNeed.None, progress: -1,
		app: "claude-code", title: "", message: "",
	}] };
}

function moves(
	chime: TurnChime,
	was: ProgramState | null,
	now: ProgramState | null,
	atMs: float64,
	on: boolean = true,
): boolean {
	return chime.rings(HERE, [agent(1, was)], [agent(1, now)], atMs, on);
}

test "a turn that comes back to the person rings, and nothing else does" {
	const rang = (was: ProgramState | null, now: ProgramState | null): boolean =>
		moves(new TurnChime(), was, now, 0);
	assert rang(ProgramState.Working, ProgramState.Idle);
	assert rang(ProgramState.Working, ProgramState.Done);
	assert rang(ProgramState.Working, ProgramState.Blocked);
	assert rang(ProgramState.Working, ProgramState.Error);
	assert !rang(ProgramState.Working, null);
	assert !rang(ProgramState.Blocked, ProgramState.Idle);
	assert !rang(ProgramState.Blocked, ProgramState.Blocked);
	assert !rang(ProgramState.Idle, ProgramState.Working);
	assert !rang(null, ProgramState.Blocked);
	assert !new TurnChime().rings(
		HERE, [], [agent(1, ProgramState.Blocked)], 0, true,
	);
}

test "a turn the person stopped with a key ends in silence, and the next one rings" {
	const chime = new TurnChime();
	const at: HostPane = { host: HERE, pane: 1 as PaneId };
	chime.stoppedByKey(at, agent(1, ProgramState.Working));
	assert !moves(chime, ProgramState.Working, ProgramState.Idle, 0);
	assert !moves(chime, ProgramState.Idle, ProgramState.Working, 1000);
	assert moves(chime, ProgramState.Working, ProgramState.Idle, 2000);
	chime.stoppedByKey(at, agent(1, ProgramState.Idle));
	assert moves(chime, ProgramState.Working, ProgramState.Idle, 4000);
}

test "agents that stop together ring once, and what stopped while the sound was off stays silent" {
	const chime = new TurnChime();
	assert moves(chime, ProgramState.Working, ProgramState.Done, 1000);
	assert !moves(chime, ProgramState.Working, ProgramState.Done, 1100);
	assert moves(chime, ProgramState.Working, ProgramState.Done, 1000 + BURST_MS);
	assert !moves(chime, ProgramState.Working, ProgramState.Done, 9000, false);
	assert !moves(chime, ProgramState.Done, ProgramState.Done, 9500);
}
