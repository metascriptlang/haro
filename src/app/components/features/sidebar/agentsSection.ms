import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View, ScrollView } from "../../../../../../neon/src/components/primitives";
import { AgentIcon, AgentStatus } from "../../ui/marks";
import { CHROME_ICON_SIZE, ChromeCaption, ChromeText } from "../../ui/chromeText";
import { CHROME_ALERT, CHROME_FOREGROUND, CHROME_MUTED, CHROME_SELECTED } from "../../../theme";
import { AppCommandKind } from "../../../../command/command";
import { HostId } from "../../../../workspace/hosted";
import { PaneId } from "../../../../workspace/tree";
import { ProgramState } from "../../../../vt/programStatus";
import { SidebarAgent, SidebarHost } from "../../../../surface/sidebar";
import { HaroSurface } from "../../../../surface/contract";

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

export const AGENT_ROW_HEIGHT: float64 = 30;
export const OTHER_REPO = "other";

const AGES_KEY = "agents.changed";
export const MINUTE_MS: float64 = 60000;
const AGE_TICK_MS: int32 = 30000;
export const FORGET_MS: float64 = 30 * 24 * 60 * MINUTE_MS;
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
	const repos: string[] = [];
	const groups: SidebarRow[][] = [];
	for (const h of hosts) {
		for (const agent of h.agents) {
			const repo = agent.repo == "" ? OTHER_REPO : agent.repo;
			const key = `${h.id}:pane:${agent.pane}:agent:${agent.id}`;
			let at = repos.indexOf(repo);
			if (at < 0) {
				at = repos.length;
				repos.push(repo);
				groups.push([{
					key: `repo:${repo}`, kind: RowKind.Group, host: 0, id: 0,
					text: repo, detail: "", role: RowRole.Dim,
					state: ProgramState.Idle, live: true, app: "", since: 0,
				}]);
			}
			groups[at].push({
				key: key, kind: RowKind.Agent, host: h.id, id: agent.pane,
				text: agent.title, detail: h.id == 0 ? "" : h.label,
				role: !h.live ? RowRole.Dim :
					h.shown && agent.focused ? RowRole.Selected : RowRole.Normal,
				state: agent.state, live: h.live, app: agent.app,
				since: sinceOf(ages, agentKey(h, agent)),
			});
		}
	}
	const rows: SidebarRow[] = [];
	for (const group of groups) {
		for (const row of group) { rows.push(row); }
	}
	return rows;
}

export const INSET: float64 = 8;
export const ICON_GAP: float64 = 8;
export const CAPTION_SIZE: float64 = 12;
export const TEXT_SIZE: float64 = 13;

export function SectionLabel(props: { text: Accessor<string> }): NeonNode {
	return <View style={{ height: 24, paddingLeft: INSET, flexShrink: 0,
		justifyContent: "center" }}>
		<ChromeCaption size={CAPTION_SIZE} text={props.text()} color={CHROME_MUTED} />
	</View>;
}

export function IconColumn(props: { children: NeonNode }): NeonNode {
	return <View style={{ width: CHROME_ICON_SIZE, height: CHROME_ICON_SIZE,
		marginRight: ICON_GAP, flexShrink: 0, alignItems: "center",
		justifyContent: "center" }}>
		{props.children}
	</View>;
}

export function agentRowsOf(h: HaroSurface): Accessor<SidebarRow[]> {
	const ages = readAges(h.store.get(AGES_KEY));
	return createMemo((prev: SidebarRow[] | null): SidebarRow[] => {
		const hosts = h.hosts();
		if (trackAges(ages, hosts, Date.now())) { h.store.set(AGES_KEY, agesText(ages)); }
		return agentRows(hosts, ages);
	});
}

export type RowOf = Accessor<SidebarRow>;

export function AgentGroupRow(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ height: 22, marginTop: 6, paddingLeft: INSET, flexShrink: 0,
		justifyContent: "center" }}>
		<ChromeCaption size={props.size ?? CAPTION_SIZE} text={props.row().text} color={CHROME_MUTED} />
	</View>;
}

export function AgentRowFrame(props: { haro: HaroSurface; row: RowOf; children: NeonNode }): NeonNode {
	const h = props.haro;
	const pressed = (e: NeonEvent): void => {
		const r = props.row();
		if (e.button != 1 || r.kind != RowKind.Agent) { return; }
		h.run({ kind: AppCommandKind.FocusPane, pane: { host: r.host as HostId, pane: r.id as PaneId } });
	};
	return <View style={{
		flexDirection: "row", height: AGENT_ROW_HEIGHT, marginBottom: 1,
		alignItems: "center", flexShrink: 0,
		paddingLeft: INSET, paddingRight: 6, borderRadius: 8,
		backgroundColor: props.row().role == RowRole.Selected ? CHROME_SELECTED : h.theme().background,
	}} onPointerDown={pressed}>
		{props.children}
	</View>;
}

export function AgentAppIcon(props: { row: RowOf }): NeonNode {
	return <IconColumn><AgentIcon app={props.row().app} small={false} /></IconColumn>;
}

export function AgentName(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
		<ChromeText size={props.size ?? TEXT_SIZE} text={props.row().text}
			color={props.row().role == RowRole.Dim ? CHROME_MUTED : CHROME_FOREGROUND} />
	</View>;
}

export function AgentDetail(props: { row: RowOf; size?: float64 }): NeonNode {
	return <Show when={props.row().detail != ""}>
		<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6 }}>
			<ChromeCaption size={props.size ?? CAPTION_SIZE} text={props.row().detail} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function AgentAge(props: { row: RowOf; now: Accessor<float64>; size?: float64 }): NeonNode {
	return <Show when={props.row().since > 0}>
		<View style={{ flexShrink: 0, marginLeft: 6 }}>
			<ChromeCaption size={props.size ?? CAPTION_SIZE} color={CHROME_MUTED}
				text={duration(props.now() - props.row().since)} />
		</View>
	</Show>;
}

export function AgentState(props: { row: RowOf; showLabel?: boolean }): NeonNode {
	return <View style={{ marginLeft: 6 }}>
		<AgentStatus state={props.row().state} showLabel={props.showLabel ?? true} />
	</View>;
}

export function AgentRow(props: { haro: HaroSurface; row: RowOf; now: Accessor<float64> }): NeonNode {
	return <AgentRowFrame haro={props.haro} row={props.row}>
		<AgentAppIcon row={props.row} />
		<AgentName row={props.row} />
		<AgentDetail row={props.row} />
		<AgentAge row={props.row} now={props.now} />
		<AgentState row={props.row} />
	</AgentRowFrame>;
}

export function AgentList(props: { haro: HaroSurface; children: (row: RowOf, now: Accessor<float64>) => NeonNode }): NeonNode {
	const h = props.haro;
	const agents = agentRowsOf(h);
	const [now, setNow] = createSignal<float64>(Date.now());
	const tick = setInterval((): void => { setNow(Date.now()); }, AGE_TICK_MS);
	onCleanup((): void => { clearInterval(tick); });
	const entry = (item: RowOf, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Group} fallback={props.children(item, now)}>
			<AgentGroupRow row={item} />
		</Show>;
	return <ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<ForKeyedBy each={agents()} keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
			{entry}
		</ForKeyedBy>
		<View style={{ paddingLeft: INSET, flexShrink: 0 }}>
			<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED} text={
				agents().length == 0 ? "No reported agents" : ""} />
			<ChromeCaption size={CAPTION_SIZE} color={CHROME_ALERT} text={h.hosts()
				.map((host: SidebarHost): string => host.metadataError)
				.filter((s: string): boolean => s != "").join(" · ")} />
		</View>
	</ScrollView>;
}

export function AgentsSection(props: { haro: HaroSurface }): NeonNode {
	return <View style={{ flexDirection: "column", flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<SectionLabel text="Agents" />
		<AgentList haro={props.haro}>
			{(row: RowOf, now: Accessor<float64>): NeonNode => <AgentRow haro={props.haro} row={row} now={now} />}
		</AgentList>
	</View>;
}
