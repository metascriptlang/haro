import { flush } from "../../../../neon/src/core/runtime";
import { PaneId } from "../../workspace/tree";
import { HostId, HostPane } from "../../workspace/hosted";
import {
	FoundAgent,
	focusedAgentAt,
	foundAgents,
	foundSessions,
	nextDoneAgent,
} from "../../surface/finder";
import {
	dismiss,
	filterBy,
	show,
	step,
} from "../components/features/agents/agentFinderModel";
import { focusPane } from "./paneCommands";
import { giveKeyboardToPane } from "./redraw";
import { WorkspaceView } from "./view";

export function dismissAgentFinder(this v: WorkspaceView): void {
	v.agentFinder.dismiss();
	flush();
	v.giveKeyboardToPane();
}

function agentsMatching(this v: WorkspaceView, filter: string): FoundAgent[] {
	return foundAgents(foundSessions(v.tabs(), filter));
}

export function toggleAgentFinder(this v: WorkspaceView): void {
	if (v.agentFinder.visible()) {
		v.dismissAgentFinder();
		return;
	}
	v.agentFinder.show(focusedAgentAt(v.agentsMatching("")));
}

export function filterAgents(this v: WorkspaceView, filter: string): void {
	v.agentFinder.filterBy(filter);
}

export function stepAgent(this v: WorkspaceView, by: int32): void {
	const f = v.agentFinder.finding();
	if (f === null) { return; }
	v.agentFinder.step(by, v.agentsMatching(f.filter).length as int32);
}

export function chooseAgent(this v: WorkspaceView, at: HostPane): void {
	v.dismissAgentFinder();
	v.focusPane(at);
}

export function focusNextDoneAgent(this v: WorkspaceView): void {
	const next = nextDoneAgent(v.agentsMatching(""));
	if (next === null) {
		v.host.report.note("focus_next_done_agent: no agent is done");
		return;
	}
	v.focusPane({
		host: next.host as HostId,
		pane: next.agent.pane as PaneId,
	});
}
