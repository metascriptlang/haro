import { Accessor } from "../../../../../../neon/src/core/signal";
import {
	HostId, HostTab, ProgramState, SidebarAgent, SidebarHost, SidebarPane,
	SidebarSession, SidebarTab, TabId,
} from "../../../../surface/surface";

export struct TabItem {
	at: HostTab;
	title: string;
	active: boolean;
	attention: boolean;
	zoomed: boolean;
	reported: boolean;
	state: ProgramState;
	app: string;
}

export type TabOf = Accessor<TabItem>;

function severity(state: ProgramState): int32 {
	return match (state) {
		ProgramState.Idle => 0,
		ProgramState.Done => 1,
		ProgramState.Working => 2,
		ProgramState.Blocked => 3,
		ProgramState.Error => 3,
	};
}

function agentsIn(agents: SidebarAgent[], tab: SidebarTab): SidebarAgent[] {
	return agents.filter((a: SidebarAgent): boolean =>
		tab.panes.some((p: SidebarPane): boolean => p.id == a.pane));
}

function worstState(agents: SidebarAgent[]): ProgramState {
	let worst: ProgramState = ProgramState.Idle;
	for (const agent of agents) {
		if (severity(agent.state) > severity(worst)) { worst = agent.state; }
	}
	return worst;
}

export function tabsOf(hosts: SidebarHost[]): TabItem[] {
	const host = hosts.find((h: SidebarHost): boolean => h.shown);
	if (host === null || !host.live) { return []; }
	const session = host.sessions.find((s: SidebarSession): boolean => s.active);
	if (session === null) { return []; }
	return session.tabs.map((t: SidebarTab): TabItem => {
		const agents = agentsIn(host.agents, t);
		return {
			at: { host: host.id as HostId, tab: t.id as TabId },
			title: t.title,
			active: t.active,
			attention: t.attention,
			zoomed: t.zoomed,
			reported: agents.length > 0,
			state: worstState(agents),
			app: agents.length > 0 ? agents[0].app : "",
		};
	});
}
