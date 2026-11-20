import { Session, Tab, Workspace } from "../workspace/workspace";
import { Pane, PaneId, panes } from "../workspace/tree";
import { PaneContext } from "../workspace/paneContext";
import { SidebarAgent } from "../surface/sidebar";
import { ProgramReport, appOf } from "../vt/programStatus";
import { shownState } from "../workspace/attention";

export function tabLabel(tab: Tab, tabs: Tab[]): string {
	if (tab.title !== null && tab.title != "") { return tab.title; }
	const position = tabs.filter((t: Tab): boolean => t.session == tab.session)
		.findIndex((t: Tab): boolean => t.id == tab.id);
	if (position < 0) { throw new Error("tab is absent from its Session"); }
	return `${position + 1}`;
}

export function firstContext(
	session: Session,
	tabs: Tab[],
	contexts: PaneContext[],
): PaneContext | null {
	const first = tabs.find((t: Tab): boolean => t.session == session.id);
	if (first === null) { return null; }
	const ids = first.root.panes();
	if (ids.length == 0) { return null; }
	return contexts.find((c: PaneContext): boolean => c.pane == ids[0].id);
}

export function sessionLabel(
	session: Session,
	tabs: Tab[],
	contexts: PaneContext[],
): string {
	if (session.name != "") { return session.name; }
	const context = firstContext(session, tabs, contexts);
	return context !== null && context.folder != ""
		? context.folder : `Session ${session.id as int32}`;
}

export function sessionDetail(name: string, context: PaneContext | null): string {
	return context === null ? "" : context.branch;
}

export function appLabel(app: string): string {
	return match (app) {
		"claude-code" => "Claude Code",
		"pi" => "Pi",
		"codex" => "Codex",
		_ => app,
	};
}

function usefulTitle(title: string, app: string): string {
	const text = title.trim();
	if (text == "" || text == "~" || text.startsWith("/") ||
		text.startsWith("\\") || text.startsWith("~/") ||
		text.startsWith("file://") ||
		(text.includes("@") && text.includes(":") && !text.includes(" ")) ||
		text.toLowerCase() == app.toLowerCase() ||
		text.toLowerCase() == appLabel(app).toLowerCase()) { return ""; }
	return text;
}

export function agentLabel(
	namedTab: string | null,
	count: int32,
	report: ProgramReport,
	terminalTitle: string,
	app: string,
): string {
	if (count == 1 && namedTab !== null && namedTab.trim() != "") {
		return namedTab;
	}
	if (report.title.trim() != "") { return report.title.trim(); }
	const title = usefulTitle(terminalTitle, app);
	return title != "" ? title : app != "" ? appLabel(app) : "Agent";
}

export function sidebarAgents(
	workspace: Workspace,
	contexts: PaneContext[],
	shown: boolean,
	titleOf: (pane: PaneId) => string,
): SidebarAgent[] {
	const agents: SidebarAgent[] = [];
	for (const tab of workspace.tabs) {
		const session = workspace.sessions.find((s: Session): boolean =>
			s.id == tab.session);
		if (session === null) { throw new Error("tab has no session"); }
		const paneIds = tab.root.panes();
		const inTab = contexts.filter((c: PaneContext): boolean =>
			paneIds.some((p: Pane): boolean => p.id == c.pane));
		let count: int32 = 0;
		for (const c of inTab) { count += c.programs.length as int32; }
		const name = sessionLabel(session, workspace.tabs, contexts);
		for (const c of inTab) {
			for (const report of c.programs) {
				const app = appOf(c.programs, report.id);
				agents.push({
					id: report.id, pane: c.pane as int32,
					session: session.id as int32, sessionName: name, repo: c.repo,
					title: agentLabel(tab.title, count, report, titleOf(c.pane), app),
					app: appLabel(app),
					state: report.id == ""
						? shownState(report.state, c.turns, c.seen)
						: report.state,
					need: report.need,
					progress: report.progress, message: report.message,
					focused: shown && workspace.active !== null &&
						workspace.active == tab.id && tab.focused == c.pane,
				});
			}
		}
	}
	return agents;
}
