import { PaneId } from "../../workspace/tree";
import { foreground, write } from "../paneHost";
import { ResumeRecord, commandRefusal, runsShell, typedLine } from "../resume";
import { keepSoon } from "./keep";
import { broadcastLayouts } from "./layouts";
import { Server, hostOf, log, paneIds } from "./server";

// An empty command forgets the one recorded. Returns why the record was
// refused, or "".
export function recordResume(
	this s: Server,
	pane: PaneId,
	command: string[],
): string {
	const id = pane as int32;
	if (!s.paneIds().includes(pane)) {
		s.log(`resume command for pane ${id} dropped: no such pane`);
		return `pane ${id} does not exist`;
	}
	s.resumes = s.resumes.filter((r: ResumeRecord): boolean => !(r.pane == pane));
	const refusal = command.length == 0 ? "" : commandRefusal(command);
	if (refusal != "") {
		s.log(`resume command for pane ${id} refused: ${refusal}`);
	} else if (command.length > 0) {
		s.resumes.push({ pane: pane, command: [...command] });
	}
	s.keepSoon();
	return refusal;
}

export function resumeSoon(this s: Server, records: ResumeRecord[]): void {
	if (!s.setup.resumeAgents || records.length == 0) { return; }
	const waiting = [...records];
	setTimeout((): void => {
		const _resumed = s.resumePanes(waiting);
	}, s.setup.resumeAfterMs);
}

async function resumePanes(
	this s: Server,
	waiting: ResumeRecord[],
): Promise<void> {
	let resumed: int32 = 0;
	for (const r of waiting) {
		if (s.stopping) { return; }
		const running = await s.hostOf().foreground(r.pane);
		const line = typedLine(r.command);
		if (
			!s.resumes.some(
				(x: ResumeRecord): boolean =>
					x.pane == r.pane && typedLine(x.command) == line,
			)
		) {
			continue;
		}
		if (!runsShell(running)) {
			const why = running.length == 0
				? "no foreground program seen"
				: `${running[0]} runs`;
			s.log(`pane ${r.pane as int32} not resumed: ${why}`);
			continue;
		}
		if (s.hostOf().write(r.pane, [...`${line}\r`.asBytes()])) {
			resumed += 1;
			s.log(`pane ${r.pane as int32} resumed: ${line}`);
		}
	}
	if (resumed > 0) { s.broadcastLayouts(); }
}
