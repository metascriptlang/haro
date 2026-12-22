import { Session, Tab, Workspace, sessionWith } from "../workspace/workspace";
import { PaneId, panes } from "../workspace/tree";
import { PaneContext } from "../workspace/paneContext";
import { SidebarAgent } from "../surface/sidebar";
import { ProgramReport, appOf } from "../vt/programStatus";
import { rootOf, shownState } from "../workspace/attention";
import { programOf } from "./programs";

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

export function sessionDetail(context: PaneContext | null): string {
	return context === null ? "" : context.branch;
}

export function appLabel(app: string): string {
	return programOf(app, []).name;
}

function namesPath(text: string): boolean {
	return text == "~" || text.startsWith("/") || text.startsWith("\\") ||
		text.startsWith("~/") || text.startsWith("file://");
}

function namesPrompt(text: string): boolean {
	return text.includes("@") && text.includes(":") && !text.includes(" ");
}

function namesApp(text: string, app: string): boolean {
	const lower = text.toLowerCase();
	return lower == app.toLowerCase() || lower == appLabel(app).toLowerCase();
}

function usefulTitle(title: string, app: string): string {
	const text = title.trim();
	return namesPath(text) || namesPrompt(text) || namesApp(text, app)
		? ""
		: text;
}

function startsTitle(c: int32): boolean {
	if (c < 0x80) {
		return (c >= "0".code && c <= "9".code) || (c >= "A".code && c <= "Z".code) ||
			(c >= "a".code && c <= "z".code) || c == "~".code || c == "/".code ||
			c == "\\".code || c == "[".code || c == "(".code || c == "\"".code || c == "'".code;
	}
	return c != 0xb7 && !(c >= 0x2000 && c <= 0x2bff);
}

export function sessionTitle(title: string): string {
	let at = 0;
	while (at < title.length && !startsTitle(title.charCodeAt(at))) { at += 1; }
	const text = title.slice(at).trim();
	return text.startsWith("[ ! ] ") || text.startsWith("[ . ] ") ? text.slice(6).trim() : text;
}

function withoutFrame(title: string, app: string, folder: string): string {
	const parts = title.split(" - ");
	const last = parts[parts.length - 1].trim();
	if (parts.length > 1 && folder != "" && last == folder) { parts.pop(); }
	if (parts.length > 0) {
		const lead = parts[0].trim();
		const icon = lead.length == 1 && lead.charCodeAt(0) >= 0x80;
		if (icon || namesApp(lead, app)) { parts.shift(); }
	}
	return parts.join(" - ").trim();
}

export function agentLabel(
	namedTab: string | null,
	count: int32,
	report: ProgramReport,
	terminalTitle: string,
	app: string,
	folder: string,
): string {
	const reported = sessionTitle(report.title);
	if (reported != "") { return reported; }
	const title = usefulTitle(withoutFrame(sessionTitle(terminalTitle), app, folder), app);
	if (title != "") { return title; }
	if (count == 1 && namedTab !== null && namedTab.trim() != "") { return namedTab; }
	if (folder != "") { return folder; }
	return app != "" ? appLabel(app) : "Agent";
}

struct RunningAgent {
	context: PaneContext;
	report: ProgramReport;
}

function runningAgents(tab: Tab, contexts: PaneContext[]): RunningAgent[] {
	const running: RunningAgent[] = [];
	for (const pane of tab.root.panes()) {
		const context = contexts.find((c: PaneContext): boolean =>
			c.pane == pane.id);
		const report = context === null ? null : rootOf(context);
		if (context === null || report === null) { continue; }
		running.push({ context, report });
	}
	return running;
}

export function sidebarAgents(
	workspace: Workspace,
	contexts: PaneContext[],
	shown: boolean,
	titleOf: (pane: PaneId) => string,
): SidebarAgent[] {
	const agents: SidebarAgent[] = [];
	for (const tab of workspace.tabs) {
		const session = workspace.sessionWith(tab.session);
		if (session === null) { throw new Error("tab has no session"); }
		const running = runningAgents(tab, contexts);
		const count = running.length as int32;
		const sessionName = sessionLabel(session, workspace.tabs, contexts);
		const active = shown && workspace.active !== null &&
			workspace.active == tab.id;
		for (const { context: c, report } of running) {
			const app = appOf(c.programs, "");
			agents.push({
				id: "",
				pane: c.pane as int32,
				session: session.id as int32,
				tab: tab.id as int32,
				sessionName,
				repo: c.repo,
				title: agentLabel(
					tab.title, count, report, titleOf(c.pane), app, c.folder,
				),
				app: appLabel(app),
				state: shownState(report.state, c.turns, c.seen),
				need: report.need,
				progress: report.progress,
				message: report.message,
				focused: active && tab.focused == c.pane,
			});
		}
	}
	return agents;
}
