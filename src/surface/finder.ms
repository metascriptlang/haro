import { ProgramNeed, ProgramState } from "../vt/programStatus";
import { HostId, HostPane } from "../workspace/hosted";
import { PaneId } from "../workspace/tree";
import { SidebarAgent, SidebarHost } from "./sidebar";

export struct AgentFinderView {
	filter: string;
	picked: HostPane | null;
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

export function foundPane(f: FoundAgent): HostPane {
	return { host: f.host as HostId, pane: f.agent.pane as PaneId };
}

export function focusedAgent(found: FoundAgent[]): HostPane | null {
	const focused = found.find((f: FoundAgent): boolean => f.agent.focused);
	if (focused !== null) { return foundPane(focused); }
	return found.length > 0 ? foundPane(found[0]) : null;
}

export function pickedAt(found: FoundAgent[], picked: HostPane | null): int32 {
	if (picked === null) { return 0; }
	const p = picked as HostPane;
	return Math.max(0, found.findIndex((f: FoundAgent): boolean =>
		f.host == (p.host as int32) && f.agent.pane == (p.pane as int32))) as int32;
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

test "the finder opens on the focused agent, else on the first, and none when there is none" {
	const local = machine(0, "local", true, [
		agent(1, 1, "haro", ProgramState.Idle), agent(2, 1, "haro", ProgramState.Idle),
	]);
	const first = focusedAgent(foundAgents(foundSessions([local], "")));
	assert first !== null && first.pane == (1 as PaneId);
	local.agents[1].focused = true;
	const focused = focusedAgent(foundAgents(foundSessions([local], "")));
	assert focused !== null && focused.pane == (2 as PaneId);
	assert focusedAgent([]) === null;
}

test "the picked agent keeps its place by identity when the list re-sorts" {
	const local = machine(0, "local", true, [
		agent(1, 1, "haro", ProgramState.Idle), agent(2, 2, "neon", ProgramState.Idle),
	]);
	const picked: HostPane = { host: 0 as HostId, pane: 2 as PaneId };
	assert pickedAt(foundAgents(foundSessions([local], "")), picked) == 1;
	local.agents[1].state = ProgramState.Blocked;
	const resorted = foundAgents(foundSessions([local], ""));
	assert resorted[0].agent.pane == 2 && pickedAt(resorted, picked) == 0;
	assert pickedAt(resorted, { host: 4 as HostId, pane: 2 as PaneId }) == 0;
	assert pickedAt(resorted, null) == 0;
}
