import { Accessor } from "../../../../../../neon/src/core/signal";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View, ScrollView } from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AgentStatus, AppCommandKind, CHROME_SMALL_ICON_SIZE,
	ChromeAvatarLetter, ChromeCaption,
	ChromeSmallIcon, ChromeTitle,
	CHROME_BORDER, CHROME_BUSY, CHROME_IDLE, CHROME_LIVE, CHROME_SELECTED, CHROME_MUTED,
	CHROME_STRONG, HaroSurface, HostId, ICON_MONITOR, ICON_PLUS, ICON_SERVER, PaneId, ProgramNeed, ProgramState,
	SidebarAgent, SidebarHost, SidebarPane, SidebarSession, SidebarTab, SessionId, StatusDot,
	draggedSidebarCols, machineName, sidebarPixels, sidebarRailed,
} from "../../../../surface/surface";
import {
	AgentsSection, CAPTION_SIZE, FORGET_MS, INSET, IconColumn, MINUTE_MS, RowKind, RowRole,
	SectionLabel, SidebarRow, TITLE_SIZE, agentRows, agentRowsOf, agesText, duration, readAges, trackAges,
} from "./agentsSection";
export { RowKind, RowRole, SidebarRow, duration } from "./agentsSection";

const AVATAR_COLORS: string[] = [
	"#3b82f6", "#f97316", "#22a06b", "#8b5cf6", "#ec4899", "#eab308",
];
export const AVATAR_SIZE: float64 = 13;
const AVATAR_RADIUS: float64 = 2.5;
export const AVATAR_FONT_SIZE: float32 = (AVATAR_SIZE * 11 / 18) as float32;
const ROW_HEIGHT: float64 = 24;
export const SIDEBAR_PADDING: float64 = 6;

export function avatarColor(host: int32, session: int32): string {
	return AVATAR_COLORS[(((host as int64) + (session as int64)) % 6) as int32];
}

export function lonePane(hosts: SidebarHost[]): boolean {
	let panes = 0;
	for (const h of hosts) {
		for (const t of h.tabs) { panes += t.panes.length; }
	}
	return panes == 1;
}

export function avatarInitial(text: string): string {
	if (text == "") { return "?"; }
	const first = text.charCodeAt(0);
	const second = text.length > 1 ? text.charCodeAt(1) : 0;
	const pair = first >= 0xd800 && first <= 0xdbff &&
		second >= 0xdc00 && second <= 0xdfff;
	return text.slice(0, pair ? 2 : 1).toUpperCase();
}

export function sessionOf(hosts: SidebarHost[], row: SidebarRow): SidebarSession | null {
	if (row.kind != RowKind.Session) { return null; }
	const host = hosts.find((h: SidebarHost): boolean => h.id == row.host);
	return host?.sessions.find((s: SidebarSession): boolean => s.id == row.id) ?? null;
}

export function aheadText(commits: int32): string { return `\u{2191}${commits}`; }

export function behindText(commits: int32): string { return `\u{2193}${commits}`; }

export function sidebarRows(hosts: SidebarHost[]): SidebarRow[] {
	const rows: SidebarRow[] = [];
	for (const h of hosts) {
		rows.push({
			key: `${h.id}:machine`, kind: RowKind.Machine, host: h.id, id: 0,
			text: machineName(h), detail: h.live ? "" : h.state,
			role: h.live ? RowRole.Normal : RowRole.Dim,
			state: ProgramState.Idle, live: h.live, app: "", since: 0,
		});
		for (const session of h.sessions) {
			rows.push({
				key: `${h.id}:session:${session.id}`, kind: RowKind.Session,
				host: h.id, id: session.id, text: session.name,
				detail: h.live ? session.detail : "",
				role: !h.live ? RowRole.Dim : h.shown && session.active
					? RowRole.Selected : RowRole.Normal,
				state: ProgramState.Idle, live: h.live, app: "", since: 0,
			});
		}
	}
	return rows;
}

const SIDEBAR_GRAB_PIXELS: float64 = 8;

export interface SidebarDrag {
	held: boolean;
	from: float64;
	width: float64;
}

function shownPixels(h: HaroSurface): float64 {
	return sidebarPixels(h.sidebarCols(), h.metrics.cellWidth());
}

function grabbed(this d: SidebarDrag, h: HaroSurface, e: NeonEvent): void {
	if (e.button != 1) { return; }
	d.held = true;
	d.from = e.x;
	d.width = shownPixels(h);
}

export function dragged(this d: SidebarDrag, h: HaroSurface, left: boolean, e: NeonEvent): void {
	if (!d.held) { return; }
	if (!e.pressed) { d.held = false; return; }
	const moved = left ? e.x - d.from : d.from - e.x;
	const cols = draggedSidebarCols(d.width + moved, h.metrics.cellWidth());
	if (cols != h.sidebarCols()) { h.run({ kind: AppCommandKind.ResizeSidebar, cols: cols }); }
}

export function SidebarEdge(props: { haro: HaroSurface; left: Accessor<boolean>; drag: SidebarDrag }): NeonNode {
	const h = props.haro;
	const at = (): float64 => shownPixels(h) - SIDEBAR_GRAB_PIXELS / 2;
	return <View
		style={{ position: "absolute", top: 0, bottom: 0, width: SIDEBAR_GRAB_PIXELS, cursor: "col-resize",
			left: props.left() ? at() : null, right: props.left() ? null : at() }}
		onPointerDown={(e: NeonEvent): void => { props.drag.grabbed(h, e); }} />;
}

export function Sidebar(props: {
	haro: HaroSurface;
	section?: "sessions" | "agents";
	slot?: (name: string, shipped: () => NeonNode) => NeonNode;
}): NeonNode {
	const h = props.haro;
	const slot = props.slot ?? null;
	const section = (name: string, shipped: () => NeonNode): NeonNode =>
		slot === null ? shipped() : slot(name, shipped);
	const m = h.metrics;
	const well = (): string => h.theme().background;
	const agents = agentRowsOf(h);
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
	const machineRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ flexDirection: "row", alignItems: "center",
			height: ROW_HEIGHT, marginTop: 2, paddingLeft: INSET, paddingRight: 6, flexShrink: 0 }}>
			<IconColumn><ChromeSmallIcon icon={item().host == 0 ? ICON_MONITOR : ICON_SERVER}
				color={CHROME_MUTED} /></IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED}
					text={item().detail == "" ? item().text
						: `${item().text} · ${item().detail}`} />
			</View>
			<Show when={item().live}>
				<View style={{ width: CHROME_SMALL_ICON_SIZE, height: 20, alignItems: "center",
					justifyContent: "center", flexShrink: 0 }}
					onPointerDown={(e: NeonEvent): void => {
						if (e.button == 1) {
							h.run({ kind: AppCommandKind.NewSession,
								host: item().host as HostId, name: null });
						}
					}}>
					<ChromeSmallIcon icon={ICON_PLUS} color={CHROME_MUTED} />
				</View>
			</Show>
			<View style={{ marginLeft: 6 }}>
				<StatusDot fill={item().live ? CHROME_LIVE : null}
					ring={item().live ? null : CHROME_IDLE} spinning={false} />
			</View>
		</View>;
	const avatar = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ width: CHROME_SMALL_ICON_SIZE, height: CHROME_SMALL_ICON_SIZE,
			flexShrink: 0, justifyContent: "center" }}>
			<View style={{ width: AVATAR_SIZE, height: AVATAR_SIZE,
				borderRadius: AVATAR_RADIUS, alignItems: "center", justifyContent: "center",
				backgroundColor: item().role == RowRole.Dim
					? CHROME_BORDER : avatarColor(item().host, item().id) }}>
				<ChromeAvatarLetter text={avatarInitial(item().text)}
					size={AVATAR_FONT_SIZE} box={AVATAR_SIZE} />
			</View>
		</View>;
	const session = (item: Accessor<SidebarRow>): SidebarSession | null => sessionOf(h.hosts(), item());
	const ahead = (item: Accessor<SidebarRow>): int32 => session(item)?.ahead ?? 0;
	const behind = (item: Accessor<SidebarRow>): int32 => session(item)?.behind ?? 0;
	const sessionRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{
			flexDirection: "row", height: ROW_HEIGHT + 2, marginBottom: 1,
			alignItems: "center", flexShrink: 0,
			paddingLeft: INSET, paddingRight: 8, borderRadius: 6,
			backgroundColor: item().role == RowRole.Selected
				? CHROME_SELECTED : well(),
		}} onPointerDown={(e: NeonEvent): void => { pressed(item(), e); }}>
			<IconColumn>{avatar(item)}</IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeTitle size={TITLE_SIZE} text={item().text}
					color={item().role == RowRole.Dim ? CHROME_MUTED : CHROME_STRONG} />
			</View>
			<Show when={item().detail != ""}>
				<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6,
					maxWidth: h.sidebarCols() * m.cellWidth() * 0.45 }}>
					<ChromeCaption size={CAPTION_SIZE} text={item().detail}
						color={CHROME_MUTED} />
				</View>
			</Show>
			<Show when={(session(item)?.upstream ?? "") != ""}>
				<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0,
					marginLeft: 6, height: ROW_HEIGHT }}
					onPointerDown={(e: NeonEvent): void => {
						if (e.button != 1) { return; }
						e.stopPropagation();
						h.run({ kind: AppCommandKind.SyncSession,
							session: { host: item().host as HostId, session: item().id as SessionId } });
					}}>
					<Show when={session(item)?.syncing ?? false} fallback={
						<View style={{ flexDirection: "row", alignItems: "center" }}>
							<ChromeCaption size={CAPTION_SIZE} text={aheadText(ahead(item))}
								color={ahead(item) > 0 ? CHROME_LIVE : CHROME_MUTED} />
							<View style={{ marginLeft: 3 }}>
								<ChromeCaption size={CAPTION_SIZE} text={behindText(behind(item))}
									color={behind(item) > 0 ? CHROME_BUSY : CHROME_MUTED} />
							</View>
						</View>}>
						<StatusDot fill={null} ring={CHROME_MUTED} spinning={true} />
					</Show>
				</View>
			</Show>
		</View>;
	const sessionEntry = (item: Accessor<SidebarRow>, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Machine} fallback={sessionRow(item)}>
			{machineRow(item)}
		</Show>;
	const railRow = (item: Accessor<SidebarRow>, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Session || item().kind == RowKind.Agent}>
			<View style={{
				flexDirection: "row", height: ROW_HEIGHT + 2, marginBottom: 1,
				alignItems: "center", justifyContent: "center", flexShrink: 0,
				borderRadius: 6, backgroundColor: item().role == RowRole.Selected
					? CHROME_SELECTED : well(),
			}} onPointerDown={(e: NeonEvent): void => { pressed(item(), e); }}>
				<Show when={item().kind == RowKind.Agent}
					fallback={avatar(item)}>
					<AgentIcon app={item().app} small={false} />
					<AgentStatus state={item().state} showLabel={false} />
				</Show>
			</View>
		</Show>;
	const sessionsSection = (): NeonNode => <View style={{ flexDirection: "column",
		flexShrink: 1, maxHeight: props.section === null ? "45%" : "100%" }}>
		<SectionLabel text="Sessions" />
		<ScrollView style={{ flexShrink: 1 }}>
			<ForKeyedBy each={sidebarRows(h.hosts())}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{sessionEntry}
			</ForKeyedBy>
		</ScrollView>
	</View>;
	if (props.section == "sessions") { return sessionsSection(); }
	if (props.section == "agents") { return <AgentsSection haro={h} />; }
	const rail = (): NeonNode =>
		<ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
			<ForKeyedBy each={sidebarRows(h.hosts())}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{railRow}
			</ForKeyedBy>
			<Show when={agents().length > 0}>
				<View style={{ height: 1, marginTop: 7, marginBottom: 8, marginLeft: 6,
					marginRight: 6, flexShrink: 0, backgroundColor: CHROME_BORDER }} />
			</Show>
			<ForKeyedBy each={agents()}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{railRow}
			</ForKeyedBy>
		</ScrollView>;
	return <View style={{
		flexDirection: "column", flexGrow: 0, flexShrink: 0,
		flexBasis: sidebarPixels(h.sidebarCols(), m.cellWidth()),
		width: sidebarPixels(h.sidebarCols(), m.cellWidth()), minHeight: 0,
		overflow: "hidden",
		paddingLeft: h.sidebarLeft() ? SIDEBAR_PADDING : 0, paddingRight: h.sidebarLeft() ? 0 : SIDEBAR_PADDING,
		paddingTop: 2, backgroundColor: well(),
	}}>
		<Show when={!sidebarRailed(h.sidebarCols(), m.cellWidth())} fallback={rail()}>
			{section("sessions", sessionsSection)}
			<View style={{ height: 14, flexShrink: 0 }} />
			{section("agents", (): NeonNode => <AgentsSection haro={h} />)}
		</Show>
	</View>;
}

function pane(id: int32, title: string, focused: boolean): SidebarPane {
	return { id: id, title: title, cwd: "", branch: "", focused: focused, badge: "", argv: [] };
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
			id: 1, name: "Session 1", named: true, cwd: "", detail: "main", upstream: "", ahead: 0, behind: 0, syncing: false,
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

test "each machine heads its own Sessions" {
	const hosts = [
		host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]),
		host(1, "remote", [tab(1, false, [])]),
	];
	const rows = sidebarRows(hosts);
	const text = rows.map((r: SidebarRow): string => `${r.kind as int32}:${r.text}:${r.detail}`);
	assert text.join(",") == "0:This computer:,1:Session 1:main,0:remote:,1:Session 1:main",
		text.join(",");
	assert rows[1].role == RowRole.Selected && rows[3].role == RowRole.Normal;
	assert rows[1].key != rows[3].key;
}

test "session labels stay whole for proportional renderer ellipsis" {
	let machine = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	machine.sessions[0].name = "a deliberately long workspace checkout folder";
	assert sidebarRows([machine])[1].text == machine.sessions[0].name;
}

test "an offline machine dims its Sessions and names its state" {
	let down = host(0, "local", [tab(1, true, [])]);
	down.live = false;
	down.state = "offline";
	const rows = sidebarRows([down]);
	assert rows.length == 2 && !rows[0].live && rows[0].detail == "offline";
	assert rows[1].role == RowRole.Dim && rows[1].detail == "";
	assert agentRows([down], readAges(null)).length == 0;
}

test "repository headings do not pull later Agents out of pane order" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [agent(1, ProgramState.Working, "haro"),
		agent(2, ProgramState.Blocked, "neon"), agent(3, ProgramState.Done, "haro"),
		agent(4, ProgramState.Idle, "")];
	let remote = host(1, "build", [tab(1, false, [])]);
	remote.agents = [agent(5, ProgramState.Working, "neon")];
	const rows = agentRows([local, remote], readAges(null));
	const text = rows.map((r: SidebarRow): string => `${r.text}|${r.detail}`);
	assert text.join(",") ==
		"haro|,task 1|,neon|,task 2|,haro|,task 3|,other|,task 4|,neon|,task 5|build",
		text.join(",");
	const keys = rows.map((r: SidebarRow): string => r.key);
	for (let i = 0; i < keys.length; i++) { assert keys.indexOf(keys[i]) == i; }
	const titles = rows.filter((r: SidebarRow): boolean => r.kind == RowKind.Agent).map((r: SidebarRow): string => r.text);
	assert titles.join(",") == "task 1,task 2,task 3,task 4,task 5", titles.join(",");
	assert rows[0].kind == RowKind.Group && rows[1].kind == RowKind.Agent;
	assert rows[3].state == ProgramState.Blocked;
	assert agentRows([host(0, "local", [])], readAges(null)).length == 0;
}

test "an agent's age counts since its last change of state, with done the same as idle" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [agent(1, ProgramState.Working, "haro")];
	let remote = host(1, "build", [tab(1, false, [])]);
	remote.agents = [agent(1, ProgramState.Idle, "haro")];
	const ages = readAges(null);
	assert trackAges(ages, [local, remote], 1000);
	assert ages.keys.join(",") == "/1/,build/1/", ages.keys.join(",");
	assert !trackAges(ages, [local, remote], 5000);
	local.agents = [agent(1, ProgramState.Blocked, "haro")];
	remote.agents = [agent(1, ProgramState.Done, "haro")];
	assert trackAges(ages, [local, remote], 9000);
	const rows = agentRows([local, remote], ages);
	assert rows[1].since == 9000 && rows[2].since == 1000;
	const back = readAges(agesText(ages));
	assert back.keys.join(",") == ages.keys.join(",") && back.at[0] == 9000 &&
		back.states[0] == ProgramState.Blocked && back.states[1] == ProgramState.Idle;
}

test "a gone agent's age is forgotten after thirty days, a listed one never" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [agent(1, ProgramState.Working, ""), agent(2, ProgramState.Working, "")];
	const ages = readAges(null);
	assert trackAges(ages, [local], 0);
	local.agents = [agent(2, ProgramState.Idle, "")];
	assert trackAges(ages, [local], FORGET_MS);
	assert ages.keys.length == 2;
	local.agents = [agent(2, ProgramState.Working, "")];
	assert trackAges(ages, [local], FORGET_MS + 1);
	assert ages.keys.join(",") == "/2/", ages.keys.join(",");
}

test "an age reads in minutes, hours and days as the reference rounds them" {
	assert duration(59999) == "<1m";
	assert duration(MINUTE_MS * 5) == "5m";
	assert duration(MINUTE_MS * 60 * 7 + 1) == "7h";
	assert duration(MINUTE_MS * 60 * 49) == "2d";
}
