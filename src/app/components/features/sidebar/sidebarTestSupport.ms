import {
	ProgramNeed,
	ProgramState,
	SidebarAgent,
	SidebarHost,
	SidebarPane,
	SidebarTab,
} from "../../../../surface/surface";

export function pane(id: int32, title: string, focused: boolean): SidebarPane {
	return {
		id: id, title: title, cwd: "", branch: "", focused: focused,
		badge: "", argv: [],
	};
}

export function tab(
	id: int32,
	active: boolean,
	panes: SidebarPane[],
): SidebarTab {
	return {
		id: id, session: 1, title: `t${id}`, active: active,
		attention: false, panes: panes,
	};
}

export function host(
	id: int32,
	label: string,
	tabs: SidebarTab[],
): SidebarHost {
	return {
		id: id, label: label, state: "", latency: "", reason: "",
		header: true, shown: id == 0, live: true, tabs: tabs,
		agents: [], metadataError: "",
		sessions: tabs.length == 0 ? [] : [{
			id: 1, name: "Session 1", named: true, cwd: "", detail: "main",
			upstream: "", ahead: 0, behind: 0, syncing: false,
			active: true, tabs: tabs,
		}],
	};
}

export function agent(
	pane: int32,
	state: ProgramState,
	repo: string,
): SidebarAgent {
	return {
		id: "", pane: pane, session: 1, sessionName: `s${pane}`, repo: repo,
		title: `task ${pane}`, app: "Pi", state: state,
		need: ProgramNeed.None, progress: -1, message: "", focused: false,
	};
}
