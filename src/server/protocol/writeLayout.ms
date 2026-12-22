import { ProgramReport } from "../../vt/programStatus";
import { PaneContext } from "../../workspace/paneContext";
import { TabId } from "../../workspace/tree";
import { Session, Tab } from "../../workspace/workspace";
import { countsSeenTurns, recordsAgents, tracksUpstream } from "./version";
import { node } from "./writeWorkspace";
import {
	Writer,
	flag,
	i32,
	optionalPane,
	optionalTab,
	optionalText,
	pane,
	tab,
	text,
	texts,
	u32,
	u64,
} from "./writer";

function session(this w: Writer, s: Session): void {
	w.i32(s.id as int32);
	w.text(s.name);
	w.optionalTab(s.active);
	w.i32(s.cols);
	w.i32(s.rows);
}

function tabTree(this w: Writer, t: Tab): void {
	w.tab(t.id);
	w.i32(t.session as int32);
	w.optionalText(t.title);
	w.node(t.root, 1);
	w.pane(t.focused);
	w.optionalPane(t.zoomed);
}

function program(this w: Writer, p: ProgramReport): void {
	w.text(p.id);
	w.i32(p.state as int32);
	w.i32(p.need as int32);
	w.i32(p.progress);
	w.text(p.app);
	w.text(p.title);
	w.text(p.message);
}

function context(this w: Writer, c: PaneContext): void {
	w.pane(c.pane);
	w.text(c.cwd);
	w.text(c.root);
	w.text(c.folder);
	w.text(c.repo);
	w.text(c.branch);
	w.text(c.error);
	w.u32(c.programs.length as uint32);
	for (const p of c.programs) { w.program(p); }
	if (countsSeenTurns(w.version)) {
		w.u64(c.turns);
		w.u64(c.seen);
		w.texts(c.foreground);
	}
	if (recordsAgents(w.version)) { w.text(c.resumes); }
	if (tracksUpstream(w.version)) {
		w.text(c.upstream);
		w.i32(c.ahead);
		w.i32(c.behind);
		w.flag(c.syncing);
	}
}

export function layout(
	this w: Writer,
	sessions: Session[],
	tabs: Tab[],
	active: TabId | null,
	contexts: PaneContext[],
): void {
	w.u32(sessions.length as uint32);
	for (const s of sessions) { w.session(s); }
	w.u32(tabs.length as uint32);
	for (const t of tabs) { w.tabTree(t); }
	w.optionalTab(active);
	w.u32(contexts.length as uint32);
	for (const c of contexts) { w.context(c); }
}
