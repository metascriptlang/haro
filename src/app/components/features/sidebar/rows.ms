import { Accessor } from "../../../../../../neon/src/core/signal";
import { AppCommand, AppCommandKind } from "../../../../command/command";
import { HostId } from "../../../../workspace/hosted";
import { PaneId, SessionId } from "../../../../workspace/tree";
import { ProgramState } from "../../../../vt/programStatus";
import {
	SidebarAgent,
	SidebarHost,
	SidebarSession,
	machineName,
} from "../../../../surface/sidebar";
import { AgentAges, ageKey } from "./agentAges";

export enum RowKind {
	Machine,
	Session,
	Group,
	Agent,
}

export enum RowRole {
	Selected,
	Normal,
	Dim,
}

export struct SidebarRow {
	key: string;
	kind: RowKind;
	host: int32;
	id: int32;
	text: string;
	detail: string;
	role: RowRole;
	state: ProgramState;
	live: boolean;
	app: string;
	since: float64;
}

export type RowOf = Accessor<SidebarRow>;

const OTHER_REPO = "other";

function roleOn(h: SidebarHost, current: boolean): RowRole {
	if (!h.live) { return RowRole.Dim; }
	return h.shown && current ? RowRole.Selected : RowRole.Normal;
}

function machineRow(h: SidebarHost): SidebarRow {
	return {
		key: `${h.id}:machine`, kind: RowKind.Machine, host: h.id, id: 0,
		text: machineName(h), detail: h.live ? "" : h.state,
		role: roleOn(h, false), state: ProgramState.Idle, live: h.live,
		app: "", since: 0,
	};
}

function sessionRow(h: SidebarHost, session: SidebarSession): SidebarRow {
	return {
		key: `${h.id}:session:${session.id}`, kind: RowKind.Session,
		host: h.id, id: session.id, text: session.name,
		detail: h.live ? session.detail : "",
		role: roleOn(h, session.active), state: ProgramState.Idle, live: h.live,
		app: "", since: 0,
	};
}

export function sessionRows(hosts: SidebarHost[]): SidebarRow[] {
	const rows: SidebarRow[] = [];
	for (const h of hosts) {
		rows.push(machineRow(h));
		for (const session of h.sessions) { rows.push(sessionRow(h, session)); }
	}
	return rows;
}

function groupRow(repo: string): SidebarRow {
	return {
		key: `repo:${repo}`, kind: RowKind.Group, host: 0, id: 0,
		text: repo, detail: "", role: RowRole.Dim,
		state: ProgramState.Idle, live: true, app: "", since: 0,
	};
}

function agentRow(
	h: SidebarHost,
	a: SidebarAgent,
	ages: AgentAges,
): SidebarRow {
	return {
		key: `${h.id}:pane:${a.pane}:agent:${a.id}`, kind: RowKind.Agent,
		host: h.id, id: a.pane, text: a.title,
		detail: h.id == 0 ? "" : h.label,
		role: roleOn(h, a.focused), state: a.state, live: h.live,
		app: a.app, since: ages.get(ageKey(h, a))?.since ?? 0,
	};
}

export function agentRows(hosts: SidebarHost[], ages: AgentAges): SidebarRow[] {
	const groups = new Map<string, SidebarRow[]>();
	for (const h of hosts) {
		for (const agent of h.agents) {
			const repo = agent.repo == "" ? OTHER_REPO : agent.repo;
			const group = groups.get(repo) ?? [groupRow(repo)];
			group.push(agentRow(h, agent, ages));
			groups.set(repo, group);
		}
	}
	const rows: SidebarRow[] = [];
	for (const group of groups.values()) {
		for (const row of group) { rows.push(row); }
	}
	return rows;
}

export function sessionOf(
	hosts: SidebarHost[],
	row: SidebarRow,
): SidebarSession | null {
	if (row.kind != RowKind.Session) { return null; }
	const host = hosts.find((h: SidebarHost): boolean => h.id == row.host);
	return host?.sessions
		.find((s: SidebarSession): boolean => s.id == row.id) ?? null;
}

export function pressCommand(this row: SidebarRow): AppCommand | null {
	const host = row.host as HostId;
	return match (row.kind) {
		RowKind.Session => ({
			kind: AppCommandKind.SelectSession,
			session: { host: host, session: row.id as SessionId },
		}),
		RowKind.Agent => ({
			kind: AppCommandKind.FocusPane,
			pane: { host: host, pane: row.id as PaneId },
		}),
		RowKind.Machine | RowKind.Group => null,
	};
}
