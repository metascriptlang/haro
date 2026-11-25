import {
	Accessor, createSignal, untrack,
} from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../../neon/src/render/event";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { View, TextInput } from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AppCommandKind, CARD_RADIUS, ChromeCaption, ChromeIcon, ChromeStatusIcon, ChromeStatusText,
	ChromeText,
	HaroSurface, HostId,
	HostTab, ICON_BRANCH, ICON_CLOSE, ICON_MONITOR, ICON_PANEL_LEFT, ICON_PLUS,
	ICON_SETTINGS, ICON_TERMINAL, SidebarAgent, SidebarHost, SidebarPane,
	SidebarSession, SidebarTab, TabId, TabMark, CHROME_ALERT, CHROME_BORDER, CHROME_IDLE, CHROME_HAIRLINE,
	CHROME_SELECTED, CHROME_FOREGROUND, CHROME_MUTED, ProgramState, counted,
	machineName,
	SIDEBAR_RAIL_WIDTH, TitleStrip, sidebarPixels, sidebarRailed,
} from "../../../../surface/surface";

export const EDGE: float64 = 14;
export const PANE_MARGIN: float64 = 6;
const TAB_PADDING: float64 = 3;
export const ICON_GLYPH_RISE: float64 = 1;
export const TAB_PADDING_TOP: float64 = TAB_PADDING + ICON_GLYPH_RISE;
export const TAB_PADDING_BOTTOM: float64 = TAB_PADDING - ICON_GLYPH_RISE;
export const TAB_HEIGHT: float64 = 20 + 2 * TAB_PADDING;
export const TAB_RADIUS: float64 = 7;
export const TABS_TO_PANES: float64 = 8;
const ICON_COLUMN: float64 = 16;
const ICON_GAP: float64 = 8;

struct TabItem {
	at: HostTab;
	title: string;
	active: boolean;
	attention: boolean;
	zoomed: boolean;
	reported: boolean;
	state: ProgramState;
	app: string;
}

function severity(state: ProgramState): int32 {
	return match (state) {
		ProgramState.Idle => 0,
		ProgramState.Done => 1,
		ProgramState.Working => 2,
		ProgramState.Blocked => 3,
		ProgramState.Error => 3,
	};
}

export function tabState(agents: SidebarAgent[], tab: SidebarTab): ProgramState | null {
	let worst: ProgramState | null = null;
	for (const agent of agents) {
		if (!tab.panes.some((p: SidebarPane): boolean => p.id == agent.pane)) { continue; }
		if (worst === null || severity(agent.state) > severity(worst)) { worst = agent.state; }
	}
	return worst;
}

function tabsOf(hosts: SidebarHost[]): TabItem[] {
	const host = hosts.find((h: SidebarHost): boolean => h.shown);
	if (host === null || !host.live) { return []; }
	const session = host.sessions.find((s: SidebarSession): boolean => s.active);
	if (session === null) { return []; }
	return session.tabs.map((t: SidebarTab): TabItem => {
		const state = tabState(host.agents, t);
		const agent = host.agents.find((a: SidebarAgent): boolean =>
			t.panes.some((p: SidebarPane): boolean => p.id == a.pane));
		return {
			at: { host: host.id as HostId, tab: t.id as TabId },
			title: t.title, active: t.active, attention: t.attention, zoomed: t.zoomed,
			reported: state !== null, state: state ?? ProgramState.Idle,
			app: agent?.app ?? "",
		};
	});
}

function focusedBranch(tab: SidebarTab | null): string {
	if (tab === null) { return ""; }
	const pane = tab.panes.find((p: SidebarPane): boolean => p.focused);
	return pane === null ? "" : pane.branch;
}

struct StatusLine {
	machine: string;
	branch: string;
	agents: string;
	needs: string;
}

function statusOf(hosts: SidebarHost[]): StatusLine {
	let line: StatusLine = { machine: "", branch: "", agents: "", needs: "" };
	const host = hosts.find((h: SidebarHost): boolean => h.shown);
	if (host === null) { return line; }
	line.machine = machineName(host);
	if (!host.live) {
		line.machine += ` · ${host.reason == "" ? host.state : host.reason}`;
		return line;
	}
	const session = host.sessions.find((s: SidebarSession): boolean => s.active);
	if (session !== null) {
		line.branch = focusedBranch(session.tabs.find((t: SidebarTab): boolean => t.active));
	}
	line.agents = counted(host.agents.length as int32, "agent", "agents");
	const needs = host.agents.filter((a: SidebarAgent): boolean =>
		a.state == ProgramState.Blocked || a.state == ProgramState.Error).length as int32;
	if (needs > 0) { line.needs = `${needs} ${needs == 1 ? "needs" : "need"} you`; }
	return line;
}

function TabRenameInput(props: { haro: HaroSurface; tab: TabItem }): NeonNode {
	const h = props.haro;
	const [draft, setDraft] = createSignal<string>(
		untrack((): string => h.tabRename()?.title ?? ""),
	);
	const cancel = (): void => {
		const at = h.tabRename();
		if (at !== null && at.host == props.tab.at.host &&
			at.tab == props.tab.at.tab) {
			h.run({ kind: AppCommandKind.CancelTabRename });
		}
	};
	return <View onPointerDown={(e: NeonEvent): void => {
		e.stopPropagation();
	}}><TextInput autoFocus={true} value={draft()} placeholder="Tab number"
		style={{ width: 140, height: 24, fontFamily: "Haro UI", fontSize: 12,
			color: CHROME_FOREGROUND, backgroundColor: CHROME_SELECTED }}
		onChangeText={(text: string): void => { setDraft(text); }}
		onSubmitEditing={(e: NeonEvent): void => {
			h.run({ kind: AppCommandKind.SetTabTitle,
				tab: props.tab.at, title: draft() });
		}}
		onKeyDown={(e: NeonEvent): void => {
			e.stopPropagation();
			if (e.code == "Escape") { cancel(); }
		}}
		onBlur={(e: NeonEvent): void => { cancel(); }}
	/></View>;
}

function renaming(h: HaroSurface, at: HostTab): boolean {
	const editing = h.tabRename();
	return editing !== null && editing.host == at.host && editing.tab == at.tab;
}

const DOUBLE_CLICK_MS: float64 = 400;
const DOUBLE_CLICK_SLOP: float64 = 4;

interface StripPress {
	down: (e: NeonEvent) => void;
	up: (e: NeonEvent) => void;
}

function stripPress(h: HaroSurface): StripPress {
	let lastAt: float64 = -DOUBLE_CLICK_MS - 1;
	let lastX: float64 = 0;
	let lastY: float64 = 0;
	let second = false;
	return {
		down: (e: NeonEvent): void => {
			if (e.button != 1) { return; }
			const now = Date.now();
			second = now - lastAt >= 0 && now - lastAt <= DOUBLE_CLICK_MS &&
				Math.abs(e.x - lastX) <= DOUBLE_CLICK_SLOP && Math.abs(e.y - lastY) <= DOUBLE_CLICK_SLOP;
			lastX = e.x;
			lastY = e.y;
			if (second) {
				lastAt = -DOUBLE_CLICK_MS - 1;
				return;
			}
			lastAt = now;
			h.run({ kind: AppCommandKind.StartWindowDrag });
		},
		up: (e: NeonEvent): void => {
			if (!second) { return; }
			second = false;
			if (Math.abs(e.x - lastX) > DOUBLE_CLICK_SLOP || Math.abs(e.y - lastY) > DOUBLE_CLICK_SLOP) { return; }
			h.run({ kind: AppCommandKind.TitleBarDoubleClick });
		},
	};
}

export function TabBar(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const strip = stripPress(h);
	let previous: HostTab | null = null;
	let clickedAt: float64 = 0;
	const close = (t: TabItem): void => {
		h.run({ kind: AppCommandKind.CloseTabAt, tab: t.at });
	};
	const tab = (item: Accessor<TabItem>, index: Accessor<number>): NeonNode =>
		<View style={{
			flexDirection: "row", alignItems: "center", flexShrink: 0,
			height: TAB_HEIGHT, maxWidth: 200, marginRight: 2,
			paddingTop: TAB_PADDING_TOP, paddingBottom: TAB_PADDING_BOTTOM,
			paddingLeft: 12, paddingRight: item().active ? 6 : 14,
			borderRadius: TAB_RADIUS, borderWidth: 1, borderColor: CHROME_HAIRLINE,
			backgroundColor: item().active ? CHROME_SELECTED : h.theme().background,
		}}
			onPointerDown={(e: NeonEvent): void => {
				if (e.button == 1) {
					const at = item().at;
					h.run({ kind: AppCommandKind.SelectTab, tab: at });
					const now = Date.now();
					const last = previous;
					if (last !== null && last.host == at.host && last.tab == at.tab &&
						now - clickedAt >= 0 && now - clickedAt <= DOUBLE_CLICK_MS) {
						previous = null;
						h.run({ kind: AppCommandKind.BeginTabRename, tab: at });
					} else { previous = at; clickedAt = now; }
				} else if (e.button == 3) { close(item()); }
			}}>
			<View style={{ marginRight: 6, flexShrink: 0 }}>
				<Show when={item().reported} fallback={
					<ChromeIcon icon={ICON_TERMINAL} color={CHROME_FOREGROUND} />}>
					<AgentIcon app={item().app} small={false} />
				</Show>
			</View>
			<Show when={renaming(h, item().at)} fallback={
				<ChromeText text={item().zoomed ? `${item().title} Z` : item().title}
					color={item().active ? CHROME_FOREGROUND : CHROME_MUTED} />
			}>
				<TabRenameInput haro={h} tab={item()} />
			</Show>
			<Show when={item().reported && item().state != ProgramState.Idle}>
				<View style={{ marginLeft: 6, flexShrink: 0 }}>
					<TabMark state={item().state} />
				</View>
			</Show>
			<Show when={item().attention && !item().reported}>
				<View style={{ marginLeft: 6, width: 6, height: 6, borderRadius: 3,
					flexShrink: 0, backgroundColor: CHROME_ALERT }} />
			</Show>
			<Show when={item().active}>
				<View style={{ width: 20, height: 20, flexShrink: 0,
					marginLeft: 4, alignItems: "center", justifyContent: "center" }}
					onPointerDown={(e: NeonEvent): void => {
						e.stopPropagation();
						if (e.button == 1 || e.button == 3) { close(item()); }
					}}>
					<ChromeIcon icon={ICON_CLOSE} color={CHROME_MUTED} />
				</View>
			</Show>
		</View>;
	return <View style={{
		flexDirection: "row", alignItems: "center", height: TAB_HEIGHT,
		flexGrow: 1, flexShrink: 1, flexBasis: 0, minWidth: 0,
		paddingLeft: h.frame().inset, paddingRight: PANE_MARGIN + h.frame().inset,
		backgroundColor: h.theme().background,
	}}>
		<View style={{ flexShrink: 1, minWidth: 0,
			flexDirection: "row", overflow: "hidden" }}>
			<ForKeyedBy each={tabsOf(h.hosts())} usesIndex={true}
				keyed={(t: TabItem): int64 =>
					(t.at.host as int64) * 2147483648 + (t.at.tab as int64)}>
				{tab}
			</ForKeyedBy>
		</View>
		<View style={{ flexGrow: 1, alignSelf: "stretch" }}
			onPointerDown={strip.down} onPointerUp={strip.up} />
		<Show when={h.hosts().some((host: SidebarHost): boolean =>
			host.shown && host.live)}>
			<View style={{ width: 24, height: 24, flexShrink: 0,
				alignItems: "center", justifyContent: "center" }}
				onPointerDown={(e: NeonEvent): void => {
					if (e.button != 1) { return; }
					const host = h.hosts().find((x: SidebarHost): boolean => x.shown);
					if (host === null || !host.live) { return; }
					h.run({ kind: AppCommandKind.NewTab, host: host.id as HostId });
				}}>
				<ChromeIcon icon={ICON_PLUS} color={CHROME_MUTED} />
			</View>
		</Show>
	</View>;
}

const TOGGLE_WIDTH: float64 = 24;

export function Brand(): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center", flexGrow: 1, minWidth: 0 }}>
		<View style={{ width: ICON_COLUMN, marginRight: ICON_GAP, flexShrink: 0,
			alignItems: "center" }}>
			<ChromeText text="◈" color={CHROME_FOREGROUND} />
		</View>
		<View style={{ flexGrow: 1, minWidth: 0 }}>
			<ChromeText text="Haro" color={CHROME_FOREGROUND} />
		</View>
	</View>;
}

export function tabRowCentredOnTrafficLights(strip: TitleStrip): { top: float64; bottom: float64 } {
	if (strip.height <= 0) { return { top: PANE_MARGIN, bottom: TABS_TO_PANES }; }
	const top = Math.max(0, strip.height / 2 - TAB_HEIGHT / 2);
	return { top: top, bottom: Math.max(TABS_TO_PANES, strip.height - top - TAB_HEIGHT) };
}

export function TopBar(props: {
	haro: HaroSurface;
	sidebar: Accessor<boolean>;
	brand?: (() => NeonNode) | null;
}): NeonNode {
	const h = props.haro;
	const brand = props.brand ?? ((): NeonNode => <Brand />);
	const lead = (): float64 => h.titleBar().leading + EDGE;
	const row = (): { top: float64; bottom: float64 } => tabRowCentredOnTrafficLights(h.titleBar());
	const strip = stripPress(h);
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: row().top + TAB_HEIGHT + row().bottom, paddingTop: row().top,
		paddingBottom: row().bottom, flexShrink: 0, backgroundColor: h.theme().background }}>
		<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0,
			alignSelf: "stretch", paddingLeft: lead(), paddingRight: 8,
			width: Math.max(
				props.sidebar() ? sidebarPixels(h.sidebarCols(), h.metrics.cellWidth()) : SIDEBAR_RAIL_WIDTH,
				lead() + TOGGLE_WIDTH + 8,
			) }}>
			<View style={{ flexDirection: "row", alignItems: "center", alignSelf: "stretch",
				flexGrow: 1, minWidth: 0 }} onPointerDown={strip.down} onPointerUp={strip.up}>
				<Show when={props.sidebar() && !sidebarRailed(h.sidebarCols(), h.metrics.cellWidth())}>
					{brand()}
				</Show>
			</View>
			<View style={{ width: TOGGLE_WIDTH, height: 24, alignItems: "center",
				justifyContent: "center", flexShrink: 0 }}
				onPointerDown={(e: NeonEvent): void => {
					if (e.button == 1) { h.run({ kind: AppCommandKind.ToggleSidebar }); }
				}}>
				<ChromeIcon icon={ICON_PANEL_LEFT} color={CHROME_MUTED} />
			</View>
		</View>
		<TabBar haro={h} />
	</View>;
}

const STATUS_ITEM_GAP: float64 = 16;

function StatusLabel(props: { icon: Accessor<string>; text: Accessor<string> }): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center", flexShrink: 1, minWidth: 0,
		marginRight: STATUS_ITEM_GAP }}>
		<View style={{ marginRight: 6, flexShrink: 0 }}>
			<ChromeStatusIcon icon={props.icon()} color={CHROME_MUTED} />
		</View>
		<ChromeStatusText spans={[{ text: props.text(), style: { color: CHROME_MUTED } }]} />
	</View>;
}

export function StatusBar(props: { haro: HaroSurface; sidebar: Accessor<boolean> }): NeonNode {
	const h = props.haro;
	const line = (): StatusLine => statusOf(h.hosts());
	return <View style={{
		height: 28, flexShrink: 0, flexDirection: "row", alignItems: "center",
		paddingTop: ICON_GLYPH_RISE, paddingRight: 12, overflow: "hidden",
		backgroundColor: h.theme().background,
	}}>
		<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0,
			paddingLeft: EDGE,
			width: props.sidebar() ? sidebarPixels(h.sidebarCols(), h.metrics.cellWidth())
				: SIDEBAR_RAIL_WIDTH }}>
			<View style={{ width: ICON_COLUMN, height: 22, alignItems: "center",
				justifyContent: "center" }}
				onPointerDown={(e: NeonEvent): void => {
					if (e.button == 1) { h.run({ kind: AppCommandKind.OpenConfig }); }
				}}>
				<ChromeIcon icon={ICON_SETTINGS} color={CHROME_MUTED} />
			</View>
		</View>
		<View style={{ flexDirection: "row", alignItems: "center",
			flexGrow: 1, flexShrink: 1, minWidth: 0, overflow: "hidden" }}>
			<StatusLabel icon={ICON_MONITOR} text={line().machine} />
			<Show when={line().branch != ""}>
				<StatusLabel icon={ICON_BRANCH} text={line().branch} />
			</Show>
			<Show when={line().agents != ""}>
				<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 1, minWidth: 0 }}>
					<View style={{ width: 6, height: 6, borderRadius: 3, marginRight: 6, flexShrink: 0,
						backgroundColor: CHROME_IDLE }} />
					<ChromeStatusText spans={line().needs == "" ? [
						{ text: line().agents, style: { color: CHROME_MUTED } },
					] : [
						{ text: line().agents, style: { color: CHROME_MUTED } },
						{ text: ` · ${line().needs}`, style: { color: CHROME_ALERT } },
					]} />
				</View>
			</Show>
		</View>
	</View>;
}
