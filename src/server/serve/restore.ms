import { PaneContext } from "../../workspace/paneContext";
import { PaneId } from "../../workspace/tree";
import {
	CommandKind,
	Workspace,
	focusedPane,
	restored,
} from "../../workspace/workspace";
import { ResumeRecord } from "../resume";
import {
	PaneHolder,
	readKeptHolders,
	readKeptWorkspace,
	setAside,
} from "../workspaceFile";
import { resumeSoon } from "./resumes";
import { run } from "./commands";
import { reopenPane } from "./lostPanes";
import { Server, hostOf, log, paneIds } from "./server";

function refuseKept(this s: Server, why: string): void {
	const aside = setAside(s.setup.kept);
	const moved = aside == "" ? "" : `; it was moved to ${aside}`;
	s.log(`the kept workspace was not reopened: ${why}${moved}`);
}

export async function reopenKept(this s: Server): Promise<void> {
	const read = readKeptWorkspace(s.setup.kept);
	if (!read.ok) {
		s.refuseKept(read.error);
		return;
	}
	const kept = read.value;
	if (kept === null) {
		return;
	}
	const restored = Workspace.restored(
		s.setup.dividerCells,
		kept.sessions,
		kept.tabs,
		kept.active,
	);
	if (!restored.ok) {
		s.refuseKept(restored.error.toString());
		return;
	}
	s.workspace = restored.value;
	const held = readKeptHolders(s.setup.kept);
	if (!held.ok) {
		s.log(`which holder runs each kept pane was not read: ${held.error}`);
	}
	const holders = held.ok ? held.value : [];
	const failed: PaneId[] = [];
	for (const id of s.paneIds()) {
		const context = kept.contexts.find(
			(c: PaneContext): boolean => c.pane == id,
		);
		const holder = holders.find((p: PaneHolder): boolean => p.pane == id);
		const refused = await s.reopenPane(
			id,
			context?.cwd ?? "",
			context,
			holder?.holder ?? "",
		);
		if (refused !== null) {
			s.log(`pane ${id as int32} did not reopen: ${refused.toString()}`);
			failed.push(id);
		}
	}
	s.hostOf().focused = s.workspace.focusedPane();
	s.log(
		`reopened the kept workspace: ${s.workspace.tabs.length} tab(s), ` +
			`${s.paneIds().length} pane(s)`,
	);
	for (const pane of failed) {
		await s.run({ kind: CommandKind.ClosePane, pane: pane });
	}
	const live = s.paneIds();
	s.resumes = kept.resumes.filter((r: ResumeRecord): boolean =>
		live.includes(r.pane),
	);
	s.resumeSoon(s.resumes);
}
