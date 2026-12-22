import { PaneContext } from "../../workspace/paneContext";
import { PaneId } from "../../workspace/tree";
import {
	AgentRecord,
	agentArgv,
	flagsOf,
	recordRefusal,
	resumeCommand,
	runsShell,
} from "../agents";
import { contexts, write } from "../paneHost";
import { keepSoon } from "./keep";
import { broadcastLayouts } from "./layouts";
import { Server, hostOf, log, paneIds } from "./server";

// null when the agent running in the pane was started for one answer, so there
// is nothing to resume.
function runningFlags(
	this s: Server,
	pane: PaneId,
	agent: string,
): string | null {
	const context = s
		.hostOf()
		.contexts()
		.find((c: PaneContext): boolean => c.pane == pane);
	const argv = agentArgv(agent, context?.foreground ?? []);
	return argv === null ? "" : flagsOf(agent, argv);
}

export function recordAgent(
	this s: Server,
	pane: PaneId,
	agent: string,
	session: string,
	args: string,
): string {
	const id = pane as int32;
	if (!s.paneIds().includes(pane)) {
		s.log(`agent record for pane ${id} dropped: no such pane`);
		return `pane ${id} does not exist`;
	}
	s.agents = s.agents.filter((r: AgentRecord): boolean => !(r.pane == pane));
	if (agent == "") {
		s.keepSoon();
		return "";
	}
	const flags = args == "" ? s.runningFlags(pane, agent) : args;
	if (flags === null) {
		s.log(`agent record for pane ${id} skipped: a one-shot ${agent} run`);
		s.keepSoon();
		return "";
	}
	const refusal = recordRefusal(agent, session, flags);
	if (refusal != "") {
		s.log(`agent record for pane ${id} refused: ${refusal}`);
		return refusal;
	}
	s.agents.push({ pane: pane, agent: agent, session: session, args: flags });
	s.keepSoon();
	return "";
}

export function resumeSoon(this s: Server, records: AgentRecord[]): void {
	if (!s.setup.resumeAgents || records.length == 0) { return; }
	const waiting = [...records];
	setTimeout((): void => { s.resumeAgents(waiting); }, s.setup.resumeAfterMs);
}

export function resumeAgents(this s: Server, waiting: AgentRecord[]): void {
	if (s.stopping) { return; }
	const contexts = s.hostOf().contexts();
	let resumed: int32 = 0;
	for (const r of waiting) {
		if (
			!s.agents.some(
				(x: AgentRecord): boolean => x.pane == r.pane && x.session == r.session,
			)
		) {
			continue;
		}
		const context = contexts.find(
			(c: PaneContext): boolean => c.pane == r.pane,
		);
		const foreground = context?.foreground ?? [];
		if (!runsShell(foreground)) {
			const why = foreground.length == 0
				? "no foreground program seen"
				: `${foreground[0]} runs`;
			s.log(`pane ${r.pane as int32} not resumed: ${why}`);
			continue;
		}
		const command = resumeCommand(r);
		if (command === null) { continue; }
		if (s.hostOf().write(r.pane, [...`${command}\r`.asBytes()])) {
			resumed += 1;
			s.log(`pane ${r.pane as int32} resumed: ${command}`);
		}
	}
	if (resumed > 0) { s.broadcastLayouts(); }
}
