import { homeDir } from "std/os";
import { flush } from "../../../../neon/src/core/runtime";
import { ScrollReport } from "../../vt/vt";
import { ProgramState } from "../../vt/programStatus";
import { Pane, PaneId, panes } from "../../workspace/tree";
import { HostId, HostTab } from "../../workspace/hosted";
import { PaneContext } from "../../workspace/paneContext";
import { Session, Tab, activeTab } from "../../workspace/workspace";
import { programName } from "../../server/agents";
import {
	PaneScroll,
	SidebarHost,
	SidebarPane,
	SidebarSession,
	SidebarTab,
} from "../../surface/surface";
import {
	firstContext,
	sessionDetail,
	sessionLabel,
	sidebarAgents,
	tabLabel,
} from "../navigation";
import { paneOf } from "../panes";
import {
	LinkState,
	LinkedHost,
	anyBelled,
	contextOf,
	displayName,
	isLive,
	latencyText,
	paneLabelOf,
	stateText,
	titleOf,
} from "./linkedHost";
import { WorkspaceView, hostOf, isShown, primary } from "./view";

export function badgeOf(hosts: SidebarHost[]): int32 {
	let count: int32 = 0;
	for (const h of hosts) {
		for (const a of h.agents) {
			if (wantsThePerson(a.state)) { count += 1; }
		}
	}
	return count;
}

function wantsThePerson(state: ProgramState): boolean {
	return (
		state == ProgramState.Blocked ||
		state == ProgramState.Error ||
		state == ProgramState.Done
	);
}

function paneScroll(r: ScrollReport | null): PaneScroll | null {
	if (r === null || r.alternate) { return null; }
	return {
		total: r.total,
		offset: r.offset,
		len: r.len,
		fromBottom: Math.max(0, r.total - r.offset - r.len) as int32,
	};
}

function sidebarPane(h: LinkedHost, tab: Tab, id: PaneId): SidebarPane {
	const context = h.contextOf(id);
	const model = h.panes.paneOf(id)?.model ?? null;
	const argv = context?.foreground ?? [];
	return {
		id: id as int32,
		title: h.paneLabelOf(id),
		cwd: context?.cwd ?? "",
		branch: context?.branch ?? "",
		focused: id == tab.focused,
		badge: "",
		program: programName(argv),
		argv,
		resumes: context?.resumes ?? "",
		zoomed: tab.zoomed !== null && tab.zoomed == id,
		scroll: paneScroll(model?.scroll ?? null),
		selection: model?.reaching ?? null,
	};
}

function sidebarTab(h: LinkedHost, tab: Tab, shown: boolean): SidebarTab {
	const ids = tab.root.panes().map((p: Pane): PaneId => p.id);
	const active = h.w.active;
	return {
		id: tab.id as int32,
		session: tab.session as int32,
		title: tabLabel(tab, h.w.tabs),
		active: shown && active !== null && active == tab.id,
		attention: h.anyBelled(ids),
		zoomed: tab.zoomed !== null,
		panes: ids.map((id: PaneId): SidebarPane => sidebarPane(h, tab, id)),
	};
}

function sidebarSession(
	h: LinkedHost,
	s: Session,
	tabs: SidebarTab[],
): SidebarSession {
	const context = firstContext(s, h.w.tabs, h.contexts);
	const name = sessionLabel(s, h.w.tabs, h.contexts);
	const active = h.w.activeTab();
	return {
		id: s.id as int32,
		name,
		named: s.name != "",
		cwd: context?.cwd ?? "",
		detail: sessionDetail(name, context),
		upstream: context?.upstream ?? "",
		ahead: context?.ahead ?? 0,
		behind: context?.behind ?? 0,
		syncing: context?.syncing ?? false,
		active: active !== null && active.session == s.id,
		tabs: tabs.filter(
			(tab: SidebarTab): boolean => tab.session == (s.id as int32),
		),
	};
}

function metadataErrors(contexts: PaneContext[]): string {
	return contexts
		.map((c: PaneContext): string => c.error)
		.filter((s: string): boolean => s != "")
		.join("\n");
}

function sidebarHost(
	h: LinkedHost,
	shown: boolean,
	header: boolean,
): SidebarHost {
	const tabs = h.w.tabs.map(
		(tab: Tab): SidebarTab => sidebarTab(h, tab, shown),
	);
	return {
		id: h.id as int32,
		label: h.displayName(),
		state: h.stateText(),
		latency: h.state == LinkState.Connected ? h.latencyText() : "",
		reason: h.reason,
		header,
		shown,
		live: h.isLive(),
		sessions: h.w.sessions.map(
			(s: Session): SidebarSession => sidebarSession(h, s, tabs),
		),
		agents: sidebarAgents(h.w, h.contexts, shown, (pane: PaneId): string =>
			h.titleOf(pane),
		),
		metadataError: metadataErrors(h.contexts),
		tabs,
		home: h.id == (0 as HostId) ? homeDir() : "",
	};
}

export function sidebarHosts(this v: WorkspaceView): SidebarHost[] {
	const headed = v.hosts.length > 1 || v.primary().label != "";
	return v.hosts.map(
		(h: LinkedHost): SidebarHost => sidebarHost(h, v.isShown(h), headed),
	);
}

export function renameTarget(this v: WorkspaceView, at: HostTab): Tab | null {
	const h = v.hostOf(at.host);
	if (h === null || !v.isShown(h) || !h.isLive()) { return null; }
	const active = h.w.activeTab();
	if (active === null) { return null; }
	const session = active.session;
	return h.w.tabs.find(
		(t: Tab): boolean => t.id == at.tab && t.session == session,
	);
}

export function showHosts(this v: WorkspaceView): void {
	const editing = v.tabRename();
	if (
		editing !== null &&
		v.renameTarget({
			host: editing.host,
			tab: editing.tab,
		}) === null
	) {
		v.setTabRename(null);
	}
	v.setTabs(v.sidebarHosts());
	flush();
}
