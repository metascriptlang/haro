import { ProgramNeed, ProgramState } from "../vt/programStatus";
import { SidebarAgent, SidebarHost } from "./sidebar";

export struct AgentFinderView {
	filter: string;
	picked: int32;
}

export struct FoundSession {
	host: int32;
	session: int32;
	name: string;
	machine: string;
	agents: SidebarAgent[];
}

function urgency(state: ProgramState): int32 {
	return match (state) {
		ProgramState.Blocked | ProgramState.Error => 0,
		ProgramState.Working => 1,
		ProgramState.Done => 2,
		ProgramState.Idle => 3,
	};
}

function sessionUrgency(s: FoundSession): int32 {
	let most: int32 = 3;
	for (const a of s.agents) { most = Math.min(most, urgency(a.state)); }
	return most;
}

function matches(h: SidebarHost, a: SidebarAgent, filter: string): boolean {
	if (filter == "") { return true; }
	const text = [a.title, a.app, a.sessionName, a.repo, a.message,
		h.id == 0 ? "" : h.label].join(" ").toLowerCase();
	return text.includes(filter.toLowerCase());
}

export function foundSessions(hosts: SidebarHost[], filter: string): FoundSession[] {
	const found: FoundSession[] = [];
	for (const h of hosts) {
		if (!h.live) { continue; }
		for (const a of h.agents) {
			if (!matches(h, a, filter.trim())) { continue; }
			const at = found.findIndex((s: FoundSession): boolean =>
				s.host == h.id && s.session == a.session);
			if (at >= 0) { found[at].agents.push(a); continue; }
			found.push({ host: h.id, session: a.session, name: a.sessionName,
				machine: h.id == 0 ? "" : h.label, agents: [a] });
		}
	}
	const ranked = found.map((s: FoundSession, i: number): int32 => i as int32);
	ranked.sort((x: int32, y: int32): number => {
		const by = sessionUrgency(found[x]) - sessionUrgency(found[y]);
		return by != 0 ? by : x - y;
	});
	return ranked.map((i: int32): FoundSession => found[i]);
}

export struct FoundAgent {
	host: int32;
	agent: SidebarAgent;
}

export function foundAgents(sessions: FoundSession[]): FoundAgent[] {
	const out: FoundAgent[] = [];
	for (const s of sessions) {
		for (const a of s.agents) { out.push({ host: s.host, agent: a }); }
	}
	return out;
}

export function focusedAgentAt(found: FoundAgent[]): int32 {
	return Math.max(0, found.findIndex((f: FoundAgent): boolean => f.agent.focused)) as int32;
}

export function nextDoneAgent(found: FoundAgent[]): FoundAgent | null {
	const count = found.length as int32;
	const from = found.findIndex((f: FoundAgent): boolean => f.agent.focused) as int32;
	for (let step: int32 = 1; step <= count; step++) {
		const f = found[(from + step) % count];
		if (f.agent.state == ProgramState.Done) { return f; }
	}
	return null;
}

function agent(pane: int32, session: int32, name: string, state: ProgramState): SidebarAgent {
	return {
		id: "", pane: pane, session: session, sessionName: name, repo: "haro",
		title: `agent ${pane}`, app: "Claude Code", state: state,
		need: ProgramNeed.None, progress: -1, message: "", focused: false,
	};
}

function machine(id: int32, label: string, live: boolean, agents: SidebarAgent[]): SidebarHost {
	return {
		id: id, label: label, state: "", latency: "", reason: "", header: false,
		shown: id == 0, live: live, sessions: [], agents: agents, metadataError: "",
		tabs: [], home: "",
	};
}

test "agents group under their session, and a session with an agent that needs you comes first" {
	const local = machine(0, "local", true, [
		agent(1, 1, "haro", ProgramState.Working),
		agent(2, 2, "neon", ProgramState.Idle),
		agent(3, 1, "haro", ProgramState.Done),
	]);
	const build = machine(4, "build", true, [agent(1, 1, "haro", ProgramState.Blocked)]);
	const sessions = foundSessions([local, build], "");
	assert sessions.length == 3;
	assert sessions[0].host == 4 && sessions[0].machine == "build";
	assert sessions[1].name == "haro" && sessions[1].agents.length == 2;
	assert sessions[2].name == "neon";
	const agents = foundAgents(sessions);
	assert agents.length == 4 && agents[0].host == 4 && agents[1].agent.pane == 1;
}

test "the filter matches an agent's title, app, session, repo or machine, ignoring case" {
	const local = machine(0, "local", true, [
		agent(1, 1, "haro", ProgramState.Working), agent(2, 2, "neon", ProgramState.Idle),
	]);
	const build = machine(4, "build", true, [agent(3, 3, "void", ProgramState.Idle)]);
	assert foundAgents(foundSessions([local, build], "NEON")).length == 1;
	assert foundAgents(foundSessions([local, build], "agent 1")).length == 1;
	assert foundAgents(foundSessions([local, build], "claude")).length == 3;
	assert foundAgents(foundSessions([local, build], "build"))[0].host == 4;
	assert foundAgents(foundSessions([local, build], "  haro ")).length == 3;
	assert foundAgents(foundSessions([local, build], "zzz")).length == 0;
}

test "a machine that is not connected offers no agents" {
	const down = machine(4, "build", false, [agent(1, 1, "haro", ProgramState.Blocked)]);
	assert foundSessions([down], "").length == 0;
}

test "the finder opens on the focused agent, else on the first" {
	const local = machine(0, "local", true, [
		agent(1, 1, "haro", ProgramState.Idle), agent(2, 1, "haro", ProgramState.Idle),
	]);
	assert focusedAgentAt(foundAgents(foundSessions([local], ""))) == 0;
	local.agents[1].focused = true;
	assert focusedAgentAt(foundAgents(foundSessions([local], ""))) == 1;
}

test "the next done agent is the first done one after the focused agent, from the top when none is focused, wrapping round, else none" {
	const local = machine(0, "local", true, [
		agent(1, 1, "haro", ProgramState.Done), agent(2, 1, "haro", ProgramState.Working),
		agent(3, 1, "haro", ProgramState.Done), agent(4, 1, "haro", ProgramState.Idle),
	]);
	const found = (): FoundAgent[] => foundAgents(foundSessions([local], ""));
	assert nextDoneAgent(found())?.agent.pane == 1;
	local.agents[2].focused = true;
	assert nextDoneAgent(found())?.agent.pane == 1;
	local.agents[2].focused = false;
	local.agents[0].focused = true;
	assert nextDoneAgent(found())?.agent.pane == 3;
	local.agents[2].state = ProgramState.Idle;
	assert nextDoneAgent(found())?.agent.pane == 1;
	local.agents[0].state = ProgramState.Idle;
	assert nextDoneAgent(found()) === null;
	assert nextDoneAgent([]) === null;
}
