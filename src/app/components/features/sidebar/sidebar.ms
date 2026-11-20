import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View, ScrollView } from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AppCommandKind, ChromeCaption, ChromeIcon, ChromeText, ChromeTitle, CHROME_ALERT,
	CHROME_BORDER, CHROME_LIVE, CHROME_SELECTED, CHROME_FOREGROUND, CHROME_MUTED,
	CHROME_STRONG, HaroSurface, HostId, ICON_BRANCH, ICON_CHEVRON_DOWN,
	ICON_CHEVRON_RIGHT, ICON_MONITOR, ICON_PLUS, PaneId, ProgramNeed, ProgramState,
	SidebarAgent, SidebarHost, SidebarPane, SidebarTab, SessionId, StateMark,
	machineName,
} from "../../../../surface/surface";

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
	collapsed: boolean;
	app: string;
}

const AVATAR_COLORS: string[] = [
	"#3b82f6", "#f97316", "#22a06b", "#8b5cf6", "#ec4899", "#eab308",
];
const ROW_HEIGHT: float64 = 24;
export const SIDEBAR_PADDING: float64 = 6;
const OTHER_REPO = "other";

export function lonePane(hosts: SidebarHost[]): boolean {
	let panes = 0;
	for (const h of hosts) {
		for (const t of h.tabs) { panes += t.panes.length; }
	}
	return panes == 1;
}

function avatarInitial(text: string): string {
	if (text == "") { return "?"; }
	const first = text.charCodeAt(0);
	const second = text.length > 1 ? text.charCodeAt(1) : 0;
	const pair = first >= 0xd800 && first <= 0xdbff &&
		second >= 0xdc00 && second <= 0xdfff;
	return text.slice(0, pair ? 2 : 1).toUpperCase();
}

export function sidebarRows(hosts: SidebarHost[], collapsed: int32[]): SidebarRow[] {
	const rows: SidebarRow[] = [];
	for (const h of hosts) {
		const folded = collapsed.includes(h.id);
		rows.push({
			key: `${h.id}:machine`, kind: RowKind.Machine, host: h.id, id: 0,
			text: machineName(h), detail: h.live ? "" : h.state,
			role: h.live ? RowRole.Normal : RowRole.Dim,
			state: ProgramState.Idle, live: h.live, collapsed: folded, app: "",
		});
		if (folded) { continue; }
		for (const session of h.sessions) {
			rows.push({
				key: `${h.id}:session:${session.id}`, kind: RowKind.Session,
				host: h.id, id: session.id, text: session.name,
				detail: h.live ? session.detail : "",
				role: !h.live ? RowRole.Dim : h.shown && session.active
					? RowRole.Selected : RowRole.Normal,
				state: ProgramState.Idle, live: h.live, collapsed: false, app: "",
			});
		}
	}
	return rows;
}

export function agentRows(hosts: SidebarHost[]): SidebarRow[] {
	const repos: string[] = [];
	for (const h of hosts) {
		for (const agent of h.agents) {
			const repo = agent.repo == "" ? OTHER_REPO : agent.repo;
			if (!repos.includes(repo)) { repos.push(repo); }
		}
	}
	const rows: SidebarRow[] = [];
	for (const repo of repos) {
		rows.push({
			key: `repo:${repo}`, kind: RowKind.Group, host: 0, id: 0,
			text: repo, detail: "", role: RowRole.Dim,
			state: ProgramState.Idle, live: true, collapsed: false, app: "",
		});
		for (const h of hosts) {
			for (const agent of h.agents) {
				if ((agent.repo == "" ? OTHER_REPO : agent.repo) != repo) { continue; }
				rows.push({
					key: `${h.id}:pane:${agent.pane}:agent:${agent.id}`,
					kind: RowKind.Agent, host: h.id, id: agent.pane,
					text: agent.sessionName,
					detail: h.id == 0 ? "" : h.label,
					role: !h.live ? RowRole.Dim :
						h.shown && agent.focused ? RowRole.Selected : RowRole.Normal,
					state: agent.state, live: h.live, collapsed: false, app: agent.app,
				});
			}
		}
	}
	return rows;
}

const INSET: float64 = 8;
const ICON_COLUMN: float64 = 16;
const ICON_GAP: float64 = 8;

function SectionLabel(props: { text: Accessor<string> }): NeonNode {
	return <View style={{ height: 24, paddingLeft: INSET, flexShrink: 0,
		justifyContent: "center" }}>
		<ChromeCaption text={props.text()} color={CHROME_MUTED} />
	</View>;
}

function IconColumn(props: { children: NeonNode }): NeonNode {
	return <View style={{ width: ICON_COLUMN, height: ICON_COLUMN, marginRight: ICON_GAP,
		flexShrink: 0, alignItems: "center", justifyContent: "center" }}>
		{props.children}
	</View>;
}

export function Sidebar(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const m = h.metrics;
	const well = (): string => h.theme().background;
	const [collapsed, setCollapsed] = createSignal<int32[]>([]);
	const pressed = (r: SidebarRow, e: NeonEvent): void => {
		if (e.button != 1) { return; }
		const host = r.host as HostId;
		if (r.kind == RowKind.Session) {
			h.run({ kind: AppCommandKind.SelectSession,
				session: { host: host, session: r.id as SessionId } });
		} else if (r.kind == RowKind.Agent) {
			h.run({ kind: AppCommandKind.FocusPane,
				pane: { host: host, pane: r.id as PaneId } });
		}
	};
	const fold = (host: int32): void => {
		const now = collapsed();
		setCollapsed(now.includes(host)
			? now.filter((x: int32): boolean => x != host) : [...now, host]);
	};
	const machineRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ flexDirection: "row", alignItems: "center",
			height: ROW_HEIGHT, marginTop: 2, paddingLeft: INSET, flexShrink: 0 }}>
			<IconColumn><ChromeIcon icon={ICON_MONITOR} color={CHROME_MUTED} /></IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeCaption text={item().detail == "" ? item().text
					: `${item().text} · ${item().detail}`} color={CHROME_MUTED} />
			</View>
			<Show when={item().live}>
				<View style={{ width: 20, height: 20, alignItems: "center",
					justifyContent: "center", flexShrink: 0 }}
					onPointerDown={(e: NeonEvent): void => {
						if (e.button == 1) {
							h.run({ kind: AppCommandKind.NewSession,
								host: item().host as HostId, name: null });
						}
					}}>
					<ChromeIcon icon={ICON_PLUS} color={CHROME_MUTED} />
				</View>
			</Show>
			<View style={{ width: 6, height: 6, borderRadius: 3, marginLeft: 4,
				marginRight: 4, flexShrink: 0,
				backgroundColor: item().live ? CHROME_LIVE : CHROME_BORDER }} />
			<View style={{ width: 20, height: 20, alignItems: "center",
				justifyContent: "center", flexShrink: 0 }}
				onPointerDown={(e: NeonEvent): void => {
					if (e.button == 1) { fold(item().host); }
				}}>
				<ChromeIcon icon={item().collapsed ? ICON_CHEVRON_RIGHT : ICON_CHEVRON_DOWN}
					color={CHROME_MUTED} />
			</View>
		</View>;
	const sessionRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{
			flexDirection: "row", height: ROW_HEIGHT + 2, marginBottom: 1,
			alignItems: "center", flexShrink: 0,
			paddingLeft: INSET, paddingRight: 8, borderRadius: 6,
			backgroundColor: item().role == RowRole.Selected
				? CHROME_SELECTED : well(),
		}} onPointerDown={(e: NeonEvent): void => { pressed(item(), e); }}>
			<IconColumn>
				<View style={{ width: ICON_COLUMN, height: ICON_COLUMN, borderRadius: 4,
					alignItems: "center", justifyContent: "center", backgroundColor:
					item().role == RowRole.Dim ? CHROME_BORDER : AVATAR_COLORS[
						(((item().host as int64) + (item().id as int64)) % 6) as int32
					] }}>
					<ChromeCaption color="#ffffff" text={avatarInitial(item().text)} />
				</View>
			</IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeTitle text={item().text} color={item().role == RowRole.Dim
					? CHROME_MUTED : CHROME_STRONG} />
			</View>
			<Show when={item().detail != ""}>
				<View style={{ flexDirection: "row", alignItems: "center",
					flexShrink: 1, minWidth: 0, marginLeft: 6,
					maxWidth: h.sidebarCols() * m.cellWidth() * 0.45 }}>
					<View style={{ marginRight: 3 }}>
						<ChromeIcon icon={ICON_BRANCH} color={CHROME_MUTED} />
					</View>
					<ChromeCaption text={item().detail} color={CHROME_MUTED} />
				</View>
			</Show>
		</View>;
	const groupRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ height: 22, marginTop: 6, paddingLeft: INSET, flexShrink: 0,
			justifyContent: "center" }}>
			<ChromeCaption text={item().text} color={CHROME_MUTED} />
		</View>;
	const agentRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{
			flexDirection: "row", height: ROW_HEIGHT, marginBottom: 1,
			alignItems: "center", flexShrink: 0,
			paddingLeft: INSET, paddingRight: 6, borderRadius: 6,
			backgroundColor: item().role == RowRole.Selected
				? CHROME_SELECTED : well(),
		}} onPointerDown={(e: NeonEvent): void => { pressed(item(), e); }}>
			<IconColumn><AgentIcon app={item().app} small={false} /></IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeText text={item().text} color={item().role == RowRole.Dim
					? CHROME_MUTED : CHROME_FOREGROUND} />
			</View>
			<Show when={item().detail != ""}>
				<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6 }}>
					<ChromeCaption text={item().detail} color={CHROME_MUTED} />
				</View>
			</Show>
			<View style={{ marginLeft: 6 }}>
				<StateMark state={item().state} />
			</View>
		</View>;
	const sessionEntry = (item: Accessor<SidebarRow>, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Machine} fallback={sessionRow(item)}>
			{machineRow(item)}
		</Show>;
	const agentEntry = (item: Accessor<SidebarRow>, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Group} fallback={agentRow(item)}>
			{groupRow(item)}
		</Show>;
	return <View style={{
		flexDirection: "column", flexGrow: 0, flexShrink: 0,
		flexBasis: h.sidebarCols() * m.cellWidth(),
		width: h.sidebarCols() * m.cellWidth(), minHeight: 0,
		overflow: "hidden", paddingLeft: SIDEBAR_PADDING, paddingRight: SIDEBAR_PADDING,
		paddingTop: 2, backgroundColor: well(),
	}}>
		<SectionLabel text="Sessions" />
		<ScrollView style={{ flexGrow: 0, flexShrink: 1, maxHeight: "45%" }}>
			<ForKeyedBy each={sidebarRows(h.hosts(), collapsed())}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{sessionEntry}
			</ForKeyedBy>
		</ScrollView>
		<View style={{ height: 14, flexShrink: 0 }} />
		<SectionLabel text="Agents" />
		<ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
			<ForKeyedBy each={agentRows(h.hosts())}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{agentEntry}
			</ForKeyedBy>
			<View style={{ paddingLeft: INSET, flexShrink: 0 }}>
				<ChromeCaption color={CHROME_MUTED} text={
					agentRows(h.hosts()).length == 0 ? "No reported agents" : ""} />
				<ChromeCaption color={CHROME_ALERT} text={h.hosts()
					.map((host: SidebarHost): string => host.metadataError)
					.filter((s: string): boolean => s != "").join(" · ")} />
			</View>
		</ScrollView>
	</View>;
}

function pane(id: int32, title: string, focused: boolean): SidebarPane {
	return { id: id, title: title, cwd: "", branch: "", focused: focused, badge: "" };
}

function tab(id: int32, active: boolean, panes: SidebarPane[]): SidebarTab {
	return { id: id, session: 1, title: `t${id}`, active: active,
		attention: false, panes: panes };
}

function host(id: int32, label: string, tabs: SidebarTab[]): SidebarHost {
	return {
		id: id, label: label, state: "", latency: "", reason: "",
		header: true, shown: id == 0, live: true, tabs: tabs,
		agents: [], metadataError: "",
		sessions: tabs.length == 0 ? [] : [{
			id: 1, name: "Session 1", named: true, cwd: "", detail: "main",
			active: true, tabs: tabs,
		}],
	};
}

function agent(pane: int32, state: ProgramState, repo: string): SidebarAgent {
	return {
		id: "", pane: pane, session: 1, sessionName: `s${pane}`, repo: repo,
		title: `task ${pane}`, app: "Pi", state: state,
		need: ProgramNeed.None, progress: -1, message: "", focused: false,
	};
}

test "avatars keep the first character whole across UTF16 pairs" {
	assert avatarInitial("alpha") == "A";
	assert avatarInitial("đồ án") == "Đ";
	assert avatarInitial("😀 task") == "😀";
	assert avatarInitial("") == "?";
}

test "each machine heads its own Sessions and folds them away" {
	const hosts = [
		host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]),
		host(1, "remote", [tab(1, false, [])]),
	];
	const rows = sidebarRows(hosts, []);
	const text = rows.map((r: SidebarRow): string => `${r.kind as int32}:${r.text}:${r.detail}`);
	assert text.join(",") == "0:This computer:,1:Session 1:main,0:remote:,1:Session 1:main",
		text.join(",");
	assert rows[1].role == RowRole.Selected && rows[3].role == RowRole.Normal;
	assert rows[1].key != rows[3].key;
	const folded = sidebarRows(hosts, [1]);
	assert folded.length == 3 && folded[2].collapsed;
}

test "session labels stay whole for proportional renderer ellipsis" {
	let machine = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	machine.sessions[0].name = "a deliberately long workspace checkout folder";
	assert sidebarRows([machine], [])[1].text == machine.sessions[0].name;
}

test "an offline machine dims its Sessions and names its state" {
	let down = host(0, "local", [tab(1, true, [])]);
	down.live = false;
	down.state = "offline";
	const rows = sidebarRows([down], []);
	assert rows.length == 2 && !rows[0].live && rows[0].detail == "offline";
	assert rows[1].role == RowRole.Dim && rows[1].detail == "";
	assert agentRows([down]).length == 0;
}

test "Agents group by repository in order of first report" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [agent(1, ProgramState.Working, "haro"),
		agent(2, ProgramState.Blocked, "neon"), agent(3, ProgramState.Done, "haro"),
		agent(4, ProgramState.Idle, "")];
	let remote = host(1, "build", [tab(1, false, [])]);
	remote.agents = [agent(5, ProgramState.Working, "neon")];
	const rows = agentRows([local, remote]);
	const text = rows.map((r: SidebarRow): string => `${r.text}|${r.detail}`);
	assert text.join(",") == "haro|,s1|,s3|,neon|,s2|,s5|build,other|,s4|", text.join(",");
	assert rows[0].kind == RowKind.Group && rows[1].kind == RowKind.Agent;
	assert rows[4].state == ProgramState.Blocked;
	assert agentRows([host(0, "local", [])]).length == 0;
}
