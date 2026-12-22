import {
	applySelected,
	followPane,
	selectedSession,
} from "../../workspace/session/selection";
import { PaneId } from "../../workspace/tree";
import {
	CommandKind,
	EventKind,
	WorkspaceCommand,
	activeSession,
	apply,
} from "../../workspace/workspace";
import { apply as applyEvent } from "../paneHost";
import { MessageKind } from "../protocol";
import { ResumeRecord } from "../resume";
import { forgetKeptWorkspace } from "../workspaceFile";
import { Client, PaneView } from "./client";
import { broadcast } from "./delivery";
import { broadcastEvent, broadcastLayouts } from "./layouts";
import { LostPane, Server, Typed, hostOf, log } from "./server";
import { stop } from "./shutdown";

export async function run(
	this s: Server,
	c: WorkspaceCommand,
	client: Client | null = null,
): Promise<void> {
	if (s.stopping) {
		return;
	}
	client?.selection.followPane(s.workspace, c);
	const selected =
		client === null
			? s.workspace.activeSession()
			: client.selection.selectedSession(s.workspace);
	const cols =
		client !== null && client.cols > 0
			? client.cols
			: (selected?.cols ?? s.cols);
	const rows =
		client !== null && client.rows > 0
			? client.rows
			: (selected?.rows ?? s.rows);
	const events =
		client === null
			? s.workspace.apply(c, cols, rows)
			: client.selection.applySelected(s.workspace, c, cols, rows);
	if (!events.ok) {
		s.log(`${c.kind.toString()} refused: ${events.error.toString()}`);
		return;
	}
	if (events.value.length > 0) { s.broadcastLayouts(); }
	const failed: PaneId[] = [];
	for (const e of events.value) {
		if (e.kind == EventKind.PaneClosed) { s.forget(e.pane); }
		s.broadcastEvent(e);
		const refused = await s.hostOf().applyEvent(e);
		if (refused !== null && e.kind == EventKind.PaneOpened) {
			const why = refused.toString();
			const reason = `pane ${e.pane as int32} did not start: ${why}`;
			s.log(reason);
			s.broadcast({ kind: MessageKind.Failed, pane: e.pane, reason: reason });
			failed.push(e.pane);
		}
		if (e.kind == EventKind.WorkspaceEmpty) {
			s.emptied = true;
			forgetKeptWorkspace(s.setup.kept);
			s.log(`the last pane closed after ${c.kind.toString()}`);
			s.stop(0);
			return;
		}
	}
	for (const pane of failed) {
		await s.run({ kind: CommandKind.ClosePane, pane: pane });
	}
}

function forget(this s: Server, pane: PaneId): void {
	s.resumes = s.resumes.filter((r: ResumeRecord): boolean => !(r.pane == pane));
	s.lost = s.lost.filter((l: LostPane): boolean => !(l.pane == pane));
	s.typed = s.typed.filter((t: Typed): boolean => !(t.pane == pane));
	s.unseen = s.unseen.filter((p: PaneId): boolean => !(p == pane));
	for (const c of s.clients) {
		c.views = c.views.filter((v: PaneView): boolean => v.pane != pane);
	}
}
