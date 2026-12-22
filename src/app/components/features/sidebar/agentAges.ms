import { ProgramState } from "../../../../vt/programStatus";
import { SidebarAgent, SidebarHost } from "../../../../surface/sidebar";

export const MINUTE_MS: float64 = 60000;
export const FORGET_MS: float64 = 30 * 24 * 60 * MINUTE_MS;

const STORED_STATES: ProgramState[] = [
	ProgramState.Idle,
	ProgramState.Working,
	ProgramState.Done,
	ProgramState.Blocked,
	ProgramState.Error,
];

export struct StateAge {
	state: ProgramState;
	since: float64;
}

export type AgentAges = Map<string, StateAge>;

export function ageKey(h: SidebarHost, a: SidebarAgent): string {
	return `${h.id == 0 ? "" : h.label}/${a.pane}/${a.id}`;
}

export function readAges(text: string | null): AgentAges {
	const ages: AgentAges = new Map<string, StateAge>();
	if (text === null) { return ages; }
	for (const line of text.split("\n")) {
		const field = line.split("\t");
		if (field.length != 3) { continue; }
		const state = field[1].parseInt();
		if (state < 0 || state >= STORED_STATES.length) { continue; }
		ages.set(field[0], {
			state: STORED_STATES[state as int32],
			since: field[2].parseInt() as float64,
		});
	}
	return ages;
}

export function agesText(ages: AgentAges): string {
	const lines: string[] = [];
	for (const [key, age] of ages) {
		const state = STORED_STATES.indexOf(age.state);
		lines.push(`${key}\t${state}\t${Math.floor(age.since)}`);
	}
	return lines.join("\n");
}

function settled(state: ProgramState): ProgramState {
	return state == ProgramState.Done ? ProgramState.Idle : state;
}

function forgetGone(
	ages: AgentAges,
	listed: Set<string>,
	now: float64,
): void {
	const gone: string[] = [];
	for (const [key, age] of ages) {
		if (!listed.has(key) && now - age.since > FORGET_MS) { gone.push(key); }
	}
	for (const key of gone) { ages.delete(key); }
}

export function trackAges(
	ages: AgentAges,
	hosts: SidebarHost[],
	now: float64,
): boolean {
	let changed = false;
	const listed = new Set<string>();
	for (const h of hosts) {
		for (const agent of h.agents) {
			const key = ageKey(h, agent);
			listed.add(key);
			const state = settled(agent.state);
			if (ages.get(key)?.state == state) { continue; }
			ages.set(key, { state: state, since: now });
			changed = true;
		}
	}
	if (changed) { forgetGone(ages, listed, now); }
	return changed;
}

export function duration(ms: float64): string {
	const minutes = Math.floor(ms / MINUTE_MS);
	if (minutes < 1) { return "<1m"; }
	if (minutes < 60) { return `${minutes}m`; }
	const hours = Math.floor(minutes / 60);
	return hours < 24 ? `${hours}h` : `${Math.floor(hours / 24)}d`;
}
