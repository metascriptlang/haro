import { TermError } from "../../controller/term";
import { PaneContext } from "../../workspace/paneContext";
import { PaneId } from "../../workspace/tree";
import { CommandKind } from "../../workspace/workspace";
import { ResumeRecord } from "../resume";
import { contexts, reopen } from "../paneHost";
import { MessageKind } from "../protocol";
import { keepSoon } from "./keep";
import { resumeSoon } from "./resumes";
import { run } from "./commands";
import { broadcast, screenReplaced } from "./delivery";
import {
	LostPane,
	Server,
	enqueue,
	hostOf,
	log,
	paneIds,
	rectOf,
} from "./server";

const STEADY_MS: float64 = 10000;
const RESTART_STEPS: int32[] = [1, 2, 4, 8, 20, 40];

export function lostByExit(code: int32): boolean {
	return code > 128 && code <= 192;
}

export function exited(this s: Server, pane: PaneId, code: int32): void {
	s.exits.push({ pane: pane, code: code });
	s.enqueue(async (): Promise<void> => { await s.closeExited(); });
}

async function closeExited(this s: Server): Promise<void> {
	const exits = s.exits;
	s.exits = [];
	for (const e of exits) {
		if (lostByExit(e.code) && !s.stopping && s.paneIds().includes(e.pane)) {
			s.keepLost(e.pane, `its shell was killed (exit ${e.code})`);
			continue;
		}
		s.log(`pane ${e.pane as int32} exited with ${e.code}`);
		s.broadcast({ kind: MessageKind.Exited, pane: e.pane, code: e.code });
		await s.run({ kind: CommandKind.ClosePane, pane: e.pane });
	}
}

function keepLost(this s: Server, pane: PaneId, why: string): void {
	const now = Date.now();
	const was = s.lost.find((l: LostPane): boolean => l.pane == pane) ?? null;
	const step =
		was === null || (was.startedAt > 0 && now - was.startedAt >= STEADY_MS)
			? 0
			: Math.min(was.step + 1, RESTART_STEPS.length - 1) as int32;
	s.lost = s.lost.filter((l: LostPane): boolean => !(l.pane == pane));
	s.lost.push({ pane: pane, step: step, startedAt: 0 });
	const delay = RESTART_STEPS[step] * s.setup.restartAfterMs;
	s.log(
		`pane ${pane as int32} lost: ${why}; ` +
			`a new shell starts in its folder in ${delay} ms`,
	);
	setTimeout((): void => {
		s.enqueue(async (): Promise<void> => {
			await s.restartLost(pane);
		});
	}, delay);
}

export async function reopenPane(
	this s: Server,
	pane: PaneId,
	cwd: string,
	kept: PaneContext | null = null,
	holder: string = "",
): Promise<TermError | null> {
	const rect = s.rectOf(pane);
	if (rect === null) {
		throw new Error(
			`internal: pane ${pane as int32} reopens outside every tab`,
		);
	}
	const refused = await s.hostOf().reopen(pane, rect, cwd, kept, holder);
	s.screenReplaced(pane);
	return refused;
}

async function restartLost(this s: Server, pane: PaneId): Promise<void> {
	if (s.stopping || !s.paneIds().includes(pane)) {
		return;
	}
	const cwd =
		s
			.hostOf()
			.contexts()
			.find((c: PaneContext): boolean => c.pane == pane)?.cwd ?? "";
	const refused = await s.reopenPane(pane, cwd);
	if (refused !== null) {
		s.keepLost(pane, `a new shell did not start: ${refused.toString()}`);
		return;
	}
	for (let i = 0; i < s.lost.length; i++) {
		if (s.lost[i].pane == pane) {
			s.lost[i].startedAt = Date.now();
		}
	}
	const where = cwd == "" ? "its start folder" : cwd;
	s.log(`pane ${pane as int32} restarted in ${where}`);
	s.keepSoon();
	s.resumeSoon(s.resumes.filter((r: ResumeRecord): boolean => r.pane == pane));
}
