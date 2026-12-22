import { PaneId } from "../../workspace/tree";
import { ResumeRecord } from "../resume";
import { writeKeptWorkspace } from "../workspaceFile";
import { Server, liveContexts, log, paneIds } from "./server";

const KEEP_AFTER_MS: int32 = 500;

export function keepSoon(this s: Server): void {
	if (s.setup.kept == "" || s.stopping || s.emptied || s.keeping !== null) {
		return;
	}
	s.keeping = setTimeout((): void => {
		s.keeping = null;
		s.keepNow();
	}, KEEP_AFTER_MS);
}

export function keepNow(this s: Server): void {
	if (s.setup.kept == "" || s.emptied || s.workspace.tabs.length == 0) {
		return;
	}
	const live: PaneId[] = s.paneIds();
	const wrote = writeKeptWorkspace(s.setup.kept, {
		sessions: s.workspace.sessions,
		tabs: s.workspace.tabs,
		active: s.workspace.active,
		contexts: s.liveContexts(live),
		resumes: s.resumes.filter((r: ResumeRecord): boolean =>
			live.includes(r.pane),
		),
	});
	if (!wrote.ok) { s.log(`the workspace was not kept: ${wrote.error}`); }
}
