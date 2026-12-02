import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View, ScrollView } from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AgentStatus, AppCommandKind, CHROME_ICON_SIZE, CHROME_SMALL_ICON_SIZE,
	ChromeAvatarLetter, ChromeCaption, ChromeIcon,
	ChromeSmallIcon, ChromeText, ChromeTitle, CHROME_ALERT,
	CHROME_BORDER, CHROME_LIVE, CHROME_SELECTED, CHROME_FOREGROUND, CHROME_MUTED,
	CHROME_STRONG, HaroSurface, HostId, ICON_BRANCH, ICON_CHEVRON_DOWN,
	ICON_CHEVRON_RIGHT, ICON_MONITOR, ICON_PLUS, ICON_SERVER, PaneId, ProgramNeed, ProgramState,
	SidebarAgent, SidebarHost, SidebarPane, SidebarTab, SessionId,
	draggedSidebarCols, machineName, sidebarPixels, sidebarRailed,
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
	since: float64;
}

const AVATAR_COLORS: string[] = [
	"#3b82f6", "#f97316", "#22a06b", "#8b5cf6", "#ec4899", "#eab308",
];
export const AVATAR_SIZE: float64 = 13;
const AVATAR_RADIUS: float64 = 2.5;
export const AVATAR_FONT_SIZE: float32 = (AVATAR_SIZE * 11 / 18) as float32;
const ROW_HEIGHT: float64 = 24;
const AGENT_ROW_HEIGHT: float64 = 30;
export const SIDEBAR_PADDING: float64 = 6;
const OTHER_REPO = "other";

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

const FOLDED_KEY = "machines.folded";

export function machineKey(h: SidebarHost): string {
	return h.id == 0 ? "@" : `@${h.label}`;
}

export function readFolded(text: string | null): string[] {
	if (text === null || text == "") { return []; }
	return text.split("\n");
}

export function avatarInitial(text: string): string {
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
			state: ProgramState.Idle, live: h.live, collapsed: folded, app: "", since: 0,
		});
		if (folded) { continue; }
		for (const session of h.sessions) {
			rows.push({
				key: `${h.id}:session:${session.id}`, kind: RowKind.Session,
				host: h.id, id: session.id, text: session.name,
				detail: h.live ? session.detail : "",
				role: !h.live ? RowRole.Dim : h.shown && session.active
					? RowRole.Selected : RowRole.Normal,
				state: ProgramState.Idle, live: h.live, collapsed: false, app: "", since: 0,
			});
		}
	}
	return rows;
}

const AGES_KEY = "agents.changed";
const MINUTE_MS: float64 = 60000;
const AGE_TICK_MS: int32 = 30000;
const FORGET_MS: float64 = 30 * 24 * 60 * MINUTE_MS;
const STATES: ProgramState[] = [ProgramState.Idle, ProgramState.Working, ProgramState.Done,
	ProgramState.Blocked, ProgramState.Error];

export interface AgentAges {
	keys: string[];
	states: ProgramState[];
	at: float64[];
}

export function agentKey(h: SidebarHost, a: SidebarAgent): string {
	return `${h.id == 0 ? "" : h.label}/${a.pane}/${a.id}`;
}

export function readAges(text: string | null): AgentAges {
	const ages: AgentAges = { keys: [], states: [], at: [] };
	if (text === null) { return ages; }
	for (const line of text.split("\n")) {
		const field = line.split("\t");
		if (field.length != 3) { continue; }
		const state = field[1].parseInt();
		if (state < 0 || state >= STATES.length) { continue; }
		ages.keys.push(field[0]);
		ages.states.push(STATES[state as int32]);
		ages.at.push(field[2].parseInt() as float64);
	}
	return ages;
}

export function agesText(ages: AgentAges): string {
	const lines: string[] = [];
	for (let i = 0; i < ages.keys.length; i++) {
		lines.push(`${ages.keys[i]}\t${STATES.indexOf(ages.states[i])}\t${Math.floor(ages.at[i])}`);
	}
	return lines.join("\n");
}

function settled(state: ProgramState): ProgramState {
	return state == ProgramState.Done ? ProgramState.Idle : state;
}

export function trackAges(ages: AgentAges, hosts: SidebarHost[], now: float64): boolean {
	let dirty = false;
	const listed: string[] = [];
	for (const h of hosts) {
		for (const agent of h.agents) {
			const key = agentKey(h, agent);
			listed.push(key);
			const state = settled(agent.state);
			const at = ages.keys.indexOf(key);
			if (at >= 0 && ages.states[at] == state) { continue; }
			if (at < 0) {
				ages.keys.push(key);
				ages.states.push(state);
				ages.at.push(now);
			} else {
				ages.states[at] = state;
				ages.at[at] = now;
			}
			dirty = true;
		}
	}
	if (!dirty) { return false; }
	for (let i = ages.keys.length - 1; i >= 0; i--) {
		if (listed.includes(ages.keys[i]) || now - ages.at[i] <= FORGET_MS) { continue; }
		ages.keys.splice(i, 1);
		ages.states.splice(i, 1);
		ages.at.splice(i, 1);
	}
	return true;
}

function sinceOf(ages: AgentAges, key: string): float64 {
	const at = ages.keys.indexOf(key);
	return at < 0 ? 0 : ages.at[at];
}

export function duration(ms: float64): string {
	const minutes = Math.floor(ms / MINUTE_MS);
	if (minutes < 1) { return "<1m"; }
	if (minutes < 60) { return `${minutes}m`; }
	const hours = Math.floor(minutes / 60);
	return hours < 24 ? `${hours}h` : `${Math.floor(hours / 24)}d`;
}

export function agentRows(hosts: SidebarHost[], ages: AgentAges): SidebarRow[] {
	const rows: SidebarRow[] = [];
	let previous = "";
	for (const h of hosts) {
		for (const agent of h.agents) {
			const repo = agent.repo == "" ? OTHER_REPO : agent.repo;
			const key = `${h.id}:pane:${agent.pane}:agent:${agent.id}`;
			if (repo != previous) {
				rows.push({
					key: `repo:${key}`, kind: RowKind.Group, host: 0, id: 0,
					text: repo, detail: "", role: RowRole.Dim,
					state: ProgramState.Idle, live: true, collapsed: false, app: "", since: 0,
				});
				previous = repo;
			}
			rows.push({
				key: key, kind: RowKind.Agent, host: h.id, id: agent.pane,
				text: agent.title, detail: h.id == 0 ? "" : h.label,
				role: !h.live ? RowRole.Dim :
					h.shown && agent.focused ? RowRole.Selected : RowRole.Normal,
				state: agent.state, live: h.live, collapsed: false, app: agent.app,
				since: sinceOf(ages, agentKey(h, agent)),
			});
		}
	}
	return rows;
}

const INSET: float64 = 8;
const ICON_GAP: float64 = 8;
const CAPTION_SIZE: float64 = 12;
const TEXT_SIZE: float64 = 13;
const TITLE_SIZE: float64 = 14;

function SectionLabel(props: { text: Accessor<string> }): NeonNode {
	return <View style={{ height: 24, paddingLeft: INSET, flexShrink: 0,
		justifyContent: "center" }}>
		<ChromeCaption size={CAPTION_SIZE} text={props.text()} color={CHROME_MUTED} />
	</View>;
}

function IconColumn(props: { children: NeonNode }): NeonNode {
	return <View style={{ width: CHROME_ICON_SIZE, height: CHROME_ICON_SIZE,
		marginRight: ICON_GAP, flexShrink: 0, alignItems: "center",
		justifyContent: "center" }}>
		{props.children}
	</View>;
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
}): NeonNode {
	const h = props.haro;
	const m = h.metrics;
	const well = (): string => h.theme().background;
	const [folded, setFolded] = createSignal<string[]>(readFolded(h.store.get(FOLDED_KEY)));
	const collapsed = (): int32[] => h.hosts()
		.filter((x: SidebarHost): boolean => folded().includes(machineKey(x)))
		.map((x: SidebarHost): int32 => x.id);
	const ages = readAges(h.store.get(AGES_KEY));
	const [now, setNow] = createSignal<float64>(Date.now());
	const tick = setInterval((): void => { setNow(Date.now()); }, AGE_TICK_MS);
	onCleanup((): void => { clearInterval(tick); });
	const agents = createMemo((prev: SidebarRow[] | null): SidebarRow[] => {
		const hosts = h.hosts();
		if (trackAges(ages, hosts, Date.now())) { h.store.set(AGES_KEY, agesText(ages)); }
		return agentRows(hosts, ages);
	});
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
		const machine = h.hosts().find((x: SidebarHost): boolean => x.id == host);
		if (machine === null) { return; }
		const key = machineKey(machine);
		const now = folded();
		const next = now.includes(key)
			? now.filter((x: string): boolean => x != key) : [...now, key];
		setFolded(next);
		h.store.set(FOLDED_KEY, next.join("\n"));
	};
	const machineRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ flexDirection: "row", alignItems: "center",
			height: ROW_HEIGHT, marginTop: 2, paddingLeft: INSET, flexShrink: 0 }}>
			<IconColumn><ChromeSmallIcon icon={item().host == 0 ? ICON_MONITOR : ICON_SERVER}
				color={CHROME_MUTED} /></IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED}
					text={item().detail == "" ? item().text
						: `${item().text} · ${item().detail}`} />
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
				<View style={{ flexDirection: "row", alignItems: "center",
					flexShrink: 1, minWidth: 0, marginLeft: 6,
					maxWidth: h.sidebarCols() * m.cellWidth() * 0.45 }}>
					<View style={{ marginRight: 3 }}>
						<ChromeIcon icon={ICON_BRANCH} color={CHROME_MUTED} />
					</View>
					<ChromeCaption size={CAPTION_SIZE} text={item().detail}
						color={CHROME_MUTED} />
				</View>
			</Show>
		</View>;
	const groupRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ height: 22, marginTop: 6, paddingLeft: INSET, flexShrink: 0,
			justifyContent: "center" }}>
			<ChromeCaption size={CAPTION_SIZE} text={item().text} color={CHROME_MUTED} />
		</View>;
	const agentRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{
			flexDirection: "row", height: AGENT_ROW_HEIGHT, marginBottom: 1,
			alignItems: "center", flexShrink: 0,
			paddingLeft: INSET, paddingRight: 6, borderRadius: 8,
			backgroundColor: item().role == RowRole.Selected
				? CHROME_SELECTED : well(),
		}} onPointerDown={(e: NeonEvent): void => { pressed(item(), e); }}>
			<IconColumn><AgentIcon app={item().app} small={false} /></IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeText size={TEXT_SIZE} text={item().text}
					color={item().role == RowRole.Dim ? CHROME_MUTED : CHROME_FOREGROUND} />
			</View>
			<Show when={item().detail != ""}>
				<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6 }}>
					<ChromeCaption size={CAPTION_SIZE} text={item().detail}
						color={CHROME_MUTED} />
				</View>
			</Show>
			<Show when={item().since > 0}>
				<View style={{ flexShrink: 0, marginLeft: 6 }}>
					<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED}
						text={duration(now() - item().since)} />
				</View>
			</Show>
			<View style={{ marginLeft: 6 }}>
				<AgentStatus state={item().state} showLabel={true} />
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
			<ForKeyedBy each={sidebarRows(h.hosts(), collapsed())}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{sessionEntry}
			</ForKeyedBy>
		</ScrollView>
	</View>;
	const agentsSection = (): NeonNode => <View style={{ flexDirection: "column",
		flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<SectionLabel text="Agents" />
		<ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
			<ForKeyedBy each={agents()}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{agentEntry}
			</ForKeyedBy>
			<View style={{ paddingLeft: INSET, flexShrink: 0 }}>
				<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED} text={
					agents().length == 0 ? "No reported agents" : ""} />
				<ChromeCaption size={CAPTION_SIZE} color={CHROME_ALERT} text={h.hosts()
					.map((host: SidebarHost): string => host.metadataError)
					.filter((s: string): boolean => s != "").join(" · ")} />
			</View>
		</ScrollView>
	</View>;
	if (props.section == "sessions") { return sessionsSection(); }
	if (props.section == "agents") { return agentsSection(); }
	const rail = (): NeonNode =>
		<ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
			<ForKeyedBy each={sidebarRows(h.hosts(), collapsed())}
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
		overflow: "hidden", paddingLeft: SIDEBAR_PADDING, paddingRight: SIDEBAR_PADDING,
		paddingTop: 2, backgroundColor: well(),
	}}>
		<Show when={!sidebarRailed(h.sidebarCols(), m.cellWidth())} fallback={rail()}>
			{sessionsSection()}
			<View style={{ height: 14, flexShrink: 0 }} />
			{agentsSection()}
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
