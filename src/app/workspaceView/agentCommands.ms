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
import { steppedPick } from "../components/features/hosts/hostDialogModel";
import { focusPane } from "./paneCommands";
import { giveKeyboardToPane } from "./redraw";
import { WorkspaceView } from "./view";

export function dismissAgentFinder(this v: WorkspaceView): void {
	v.setAgentFinder(null);
	flush();
	v.giveKeyboardToPane();
}

function agentsMatching(this v: WorkspaceView, filter: string): FoundAgent[] {
	return foundAgents(foundSessions(v.tabs(), filter));
}

export function toggleAgentFinder(this v: WorkspaceView): void {
	if (v.agentFinder() !== null) {
		v.dismissAgentFinder();
		return;
	}
	const picked = focusedAgentAt(v.agentsMatching(""));
	v.setAgentFinder({ filter: "", picked });
}

export function filterAgents(this v: WorkspaceView, filter: string): void {
	if (v.agentFinder() !== null) { v.setAgentFinder({ filter, picked: 0 }); }
}

export function stepAgent(this v: WorkspaceView, by: int32): void {
	const f = v.agentFinder();
	if (f === null) { return; }
	const count = v.agentsMatching(f.filter).length as int32;
	v.setAgentFinder({ ...f, picked: steppedPick(f.picked, by, count) });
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
