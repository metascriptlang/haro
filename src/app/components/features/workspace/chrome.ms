import {
	Accessor, createSignal, untrack,
} from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent, stopPropagation } from "../../../../../../neon/src/render/event";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { View, TextInput } from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AgentStatus, AppCommandKind, CARD_RADIUS, ChromeCaption,
	ChromeIcon, ChromeStatusIcon, ChromeStatusText, ChromeText,
	HaroSurface, HostId, ResumeView,
	HostTab, ICON_BRANCH, ICON_CLOSE, ICON_MONITOR, ICON_PANEL_LEFT, ICON_PLUS,
	ICON_SERVER, ICON_SETTINGS, ICON_TERMINAL, SidebarAgent, SidebarHost, SidebarPane,
	SidebarSession, SidebarTab, TabId, CHROME_ALERT, CHROME_BORDER, CHROME_IDLE, CHROME_HAIRLINE, CHROME_LIVE,
	CHROME_SELECTED, CHROME_FOREGROUND, CHROME_MUTED, ProgramState, counted,
	machineName,
	SIDEBAR_RAIL_WIDTH, sidebarPixels, sidebarRailed,
} from "../../../../surface/surface";

export const EDGE: float64 = 14;
export const PANE_MARGIN: float64 = 6;
const TAB_PADDING: float64 = 3;
export const ICON_GLYPH_RISE: float64 = 1;
export const TAB_HEIGHT: float64 = 20 + 2 * TAB_PADDING;
export const TAB_RADIUS: float64 = 7;
const ICON_COLUMN: float64 = 16;
const ICON_GAP: float64 = 8;

export struct TabItem {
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

export function tabsOf(hosts: SidebarHost[]): TabItem[] {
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

export struct StatusLine {
	machine: string;
	branch: string;
	agents: string;
	needs: string;
}

export function statusOf(hosts: SidebarHost[]): StatusLine {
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

export interface StripPress {
	down: (e: NeonEvent) => void;
	up: (e: NeonEvent) => void;
}

export function stripPress(h: HaroSurface): StripPress {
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

export function paneRightMargin(h: HaroSurface): float64 {
	const f = h.frame();
	const split = f.layout.divider.cols * h.metrics.cellWidth() + f.look.gapPixels;
	return Math.max(0, split - f.inset);
}

export type TabOf = Accessor<TabItem>;

export function TabFrame(props: { haro: HaroSurface; tab: TabOf; children: NeonNode }): NeonNode {
	const h = props.haro;
	let previous: HostTab | null = null;
	let clickedAt: float64 = 0;
	return <View style={{
		flexDirection: "row", alignItems: "center", flexShrink: 0,
		height: TAB_HEIGHT, maxWidth: 200, marginRight: 2,
		paddingTop: TAB_PADDING, paddingBottom: TAB_PADDING,
		paddingLeft: 12, paddingRight: props.tab().active ? 6 : 14,
		borderRadius: TAB_RADIUS, borderWidth: 1, borderColor: props.tab().active ? CHROME_HAIRLINE : "transparent",
		backgroundColor: props.tab().active ? CHROME_SELECTED : h.theme().background,
	}}
		onPointerDown={(e: NeonEvent): void => {
			const at = props.tab().at;
			if (e.button == 1) {
				h.run({ kind: AppCommandKind.SelectTab, tab: at });
				const now = Date.now();
				const last = previous;
				if (last !== null && last.host == at.host && last.tab == at.tab &&
					now - clickedAt >= 0 && now - clickedAt <= DOUBLE_CLICK_MS) {
					previous = null;
					h.run({ kind: AppCommandKind.BeginTabRename, tab: at });
				} else { previous = at; clickedAt = now; }
			} else if (e.button == 3) { h.run({ kind: AppCommandKind.CloseTabAt, tab: at }); }
		}}>
		{props.children}
	</View>;
}

export function TabIcon(props: { tab: TabOf }): NeonNode {
	return <View style={{ marginRight: 6, flexShrink: 0 }}>
		<Show when={props.tab().reported} fallback={
			<ChromeIcon icon={ICON_TERMINAL} color={CHROME_FOREGROUND} />}>
			<AgentIcon app={props.tab().app} small={false} />
		</Show>
	</View>;
}

export function TabTitle(props: { haro: HaroSurface; tab: TabOf; size?: float64 }): NeonNode {
	return <Show when={renaming(props.haro, props.tab().at)} fallback={
		<ChromeText inkCentred={true} size={props.size}
			text={props.tab().zoomed ? `${props.tab().title} Z` : props.tab().title}
			color={props.tab().active ? CHROME_FOREGROUND : CHROME_MUTED} />
	}>
		<TabRenameInput haro={props.haro} tab={untrack((): TabItem => props.tab())} />
	</Show>;
}

export function TabState(props: { tab: TabOf }): NeonNode {
	return <Show when={props.tab().reported && props.tab().state != ProgramState.Idle}>
		<View style={{ marginLeft: 6, flexShrink: 0 }}>
			<AgentStatus state={props.tab().state} slotSize={18} showLabel={false} />
		</View>
	</Show>;
}

export function TabAttention(props: { tab: TabOf }): NeonNode {
	return <Show when={props.tab().attention && !props.tab().reported}>
		<View style={{ marginLeft: 6, width: 6, height: 6, borderRadius: 3,
			flexShrink: 0, backgroundColor: CHROME_ALERT }} />
	</Show>;
}

export function TabClose(props: { haro: HaroSurface; tab: TabOf }): NeonNode {
	return <Show when={props.tab().active}>
		<View style={{ width: 20, height: 20, flexShrink: 0,
			marginLeft: 4, alignItems: "center", justifyContent: "center" }}
			onPointerDown={(e: NeonEvent): void => {
				e.stopPropagation();
				if (e.button == 1 || e.button == 3) {
					props.haro.run({ kind: AppCommandKind.CloseTabAt, tab: props.tab().at });
				}
			}}>
			<ChromeIcon icon={ICON_CLOSE} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function Tab(props: { haro: HaroSurface; tab: TabOf }): NeonNode {
	return <TabFrame haro={props.haro} tab={props.tab}>
		<TabIcon tab={props.tab} />
		<TabTitle haro={props.haro} tab={props.tab} />
		<TabState tab={props.tab} />
		<TabAttention tab={props.tab} />
		<TabClose haro={props.haro} tab={props.tab} />
	</TabFrame>;
}

export function TabList(props: { haro: HaroSurface; children: (tab: TabOf) => NeonNode }): NeonNode {
	return <View style={{ flexShrink: 1, minWidth: 0, flexDirection: "row", overflow: "hidden" }}>
		<ForKeyedBy each={tabsOf(props.haro.hosts())} usesIndex={true}
			keyed={(t: TabItem): int64 => (t.at.host as int64) * 2147483648 + (t.at.tab as int64)}>
			{(item: TabOf, index: Accessor<number>): NeonNode => props.children(item)}
		</ForKeyedBy>
	</View>;
}

export function NewTabButton(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	return <Show when={h.hosts().some((host: SidebarHost): boolean => host.shown && host.live)}>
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
	</Show>;
}

export function WindowDragArea(props: { haro: HaroSurface }): NeonNode {
	const strip = stripPress(props.haro);
	return <View style={{ flexGrow: 1, alignSelf: "stretch" }}
		onPointerDown={strip.down} onPointerUp={strip.up} />;
}

export function TabBar(props: {
	haro: HaroSurface;
	gridWidth?: () => float64;
}): NeonNode {
	const h = props.haro;
	const basis = (): float64 => props.gridWidth?.() ?? 0;
	return <View style={{
		flexDirection: "row", alignItems: "center", height: TAB_HEIGHT,
		flexGrow: basis() > 0 ? 0 : 1, flexShrink: 1, flexBasis: basis(), minWidth: 0,
		paddingLeft: h.frame().inset,
		paddingRight: h.frame().inset + (basis() > 0 || !h.sidebarShown() ? paneRightMargin(h) : PANE_MARGIN),
		backgroundColor: h.theme().background,
	}}>
		<TabList haro={h}>{(tab: TabOf): NeonNode => <Tab haro={h} tab={tab} />}</TabList>
		<WindowDragArea haro={h} />
		<NewTabButton haro={h} />
	</View>;
}

const TOGGLE_WIDTH: float64 = 24;

export function SidebarToggle(props: { haro: HaroSurface }): NeonNode {
	return <View style={{ width: TOGGLE_WIDTH, height: 24, alignItems: "center",
		justifyContent: "center", flexShrink: 0 }}
		onPointerDown={(e: NeonEvent): void => {
			if (e.button == 1) { props.haro.run({ kind: AppCommandKind.ToggleSidebar }); }
		}}>
		<ChromeIcon icon={ICON_PANEL_LEFT} color={CHROME_MUTED} />
	</View>;
}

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

export function TopBar(props: {
	haro: HaroSurface;
	brand?: (() => NeonNode) | null;
	leftSidebar?: () => boolean;
}): NeonNode {
	const h = props.haro;
	const brand = props.brand ?? ((): NeonNode => <Brand />);
	const lead = (): float64 => h.titleBar().leading + EDGE;
	const gridWidth = (): float64 => {
		if (!h.sidebarShown() || !(props.leftSidebar?.() ?? true)) { return 0; }
		const frame = h.frame();
		if (frame.layout.cols <= 0) { return 0; }
		return frame.layout.cols * h.metrics.cellWidth() + 2 * frame.inset + paneRightMargin(h);
	};
	const leadingWidth = (): float64 => {
		const controls = lead() + TOGGLE_WIDTH + 8;
		if (gridWidth() > 0) { return controls; }
		const sidebar = h.sidebarShown() ? sidebarPixels(h.sidebarCols(), h.metrics.cellWidth()) : SIDEBAR_RAIL_WIDTH;
		return Math.max(controls, sidebar);
	};
	const height = (): float64 => h.titleBar().height > 0
		? Math.max(h.titleBar().height, TAB_HEIGHT) : TAB_HEIGHT + 2 * PANE_MARGIN;
	const strip = stripPress(h);
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: height(), flexShrink: 0, backgroundColor: h.theme().background }}>
		<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0,
			alignSelf: "stretch", paddingLeft: lead(), paddingRight: 8,
			flexGrow: gridWidth() > 0 ? 1 : 0,
			width: leadingWidth() }}>
			<View style={{ flexDirection: "row", alignItems: "center", alignSelf: "stretch",
				flexGrow: 1, minWidth: 0 }} onPointerDown={strip.down} onPointerUp={strip.up}>
				<Show when={props.haro.sidebarShown() && !sidebarRailed(h.sidebarCols(), h.metrics.cellWidth())}>
					{brand()}
				</Show>
			</View>
			<SidebarToggle haro={h} />
		</View>
		<TabBar haro={h} gridWidth={gridWidth} />
	</View>;
}

const STATUS_ITEM_GAP: float64 = 16;

export function StatusLabel(props: { icon: Accessor<string>; text: Accessor<string> }): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center", flexShrink: 1, minWidth: 0,
		marginRight: STATUS_ITEM_GAP }}>
		<View style={{ marginRight: 6, flexShrink: 0 }}>
			<ChromeStatusIcon icon={props.icon()} color={CHROME_MUTED} />
		</View>
		<ChromeStatusText spans={[{ text: props.text(), style: { color: CHROME_MUTED } }]} />
	</View>;
}

export function FooterButton(props: {
	icon: string;
	label: string;
	size: Accessor<float64>;
	activate: () => void;
}): NeonNode {
	return <View style={{ width: props.size(), height: props.size(), alignItems: "center",
		justifyContent: "center", flexShrink: 0 }}
		accessible={true} accessibilityRole="button" accessibilityLabel={props.label}
		onPointerDown={(e: NeonEvent): void => {
			if (e.button == 1) { props.activate(); }
		}}>
		<ChromeStatusIcon icon={props.icon} color={CHROME_MUTED} />
	</View>;
}

export function resumeText(r: ResumeView): string {
	return r.on ? `Resume on · ${counted(r.sessions, "session", "sessions")}` : "Resume off";
}

export function ResumeLabel(props: { resume: Accessor<ResumeView> }): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center", flexShrink: 1, minWidth: 0,
		marginRight: STATUS_ITEM_GAP }}>
		<View style={{ width: 7, height: 7, borderRadius: 3.5, marginRight: 6, flexShrink: 0,
			backgroundColor: props.resume().on ? CHROME_LIVE : CHROME_IDLE }} />
		<ChromeStatusText spans={[{ text: resumeText(props.resume()), style: { color: CHROME_MUTED } }]} />
	</View>;
}

export function AddMachineButton(props: { haro: HaroSurface; size: Accessor<float64> }): NeonNode {
	return <FooterButton icon={ICON_SERVER} label="Add machine" size={props.size()}
		activate={(): void => { props.haro.run({ kind: AppCommandKind.AddHost }); }} />;
}

export function SettingsButton(props: { haro: HaroSurface; size: Accessor<float64> }): NeonNode {
	return <FooterButton icon={ICON_SETTINGS} label="Settings" size={props.size()}
		activate={(): void => { props.haro.run({ kind: AppCommandKind.OpenConfig }); }} />;
}

export function AgentsSummary(props: { line: Accessor<StatusLine> }): NeonNode {
	return <Show when={props.line().agents != ""}>
		<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 1, minWidth: 0 }}>
			<View style={{ width: 6, height: 6, borderRadius: 3, marginRight: 6, flexShrink: 0,
				backgroundColor: CHROME_IDLE }} />
			<ChromeStatusText spans={props.line().needs == "" ? [
				{ text: props.line().agents, style: { color: CHROME_MUTED } },
			] : [
				{ text: props.line().agents, style: { color: CHROME_MUTED } },
				{ text: ` · ${props.line().needs}`, style: { color: CHROME_ALERT } },
			]} />
		</View>
	</Show>;
}

export function StatusBar(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const line = (): StatusLine => statusOf(h.hosts());
	const compact = (): boolean => !h.sidebarShown() || sidebarRailed(h.sidebarCols(), h.metrics.cellWidth());
	const buttonSize = (): float64 => compact() ? 18 : 22;
	return <View style={{
		height: 28, flexShrink: 0, flexDirection: "row", alignItems: "center",
		paddingTop: ICON_GLYPH_RISE, paddingRight: 12, overflow: "hidden",
		backgroundColor: h.theme().background,
	}}>
		<View style={{ flexDirection: "row", alignItems: "center", justifyContent: "flex-end",
			flexShrink: 0, gap: 2, paddingHorizontal: compact() ? 3 : 10,
			width: compact() ? SIDEBAR_RAIL_WIDTH : sidebarPixels(h.sidebarCols(), h.metrics.cellWidth()) }}>
			<AddMachineButton haro={h} size={buttonSize()} />
			<SettingsButton haro={h} size={buttonSize()} />
		</View>
		<View style={{ flexDirection: "row", alignItems: "center",
			flexGrow: 1, flexShrink: 1, minWidth: 0, overflow: "hidden" }}>
			<ResumeLabel resume={h.resume} />
			<StatusLabel icon={ICON_MONITOR} text={line().machine} />
			<Show when={line().branch != ""}>
				<StatusLabel icon={ICON_BRANCH} text={line().branch} />
			</Show>
			<AgentsSummary line={line()} />
		</View>
	</View>;
}
