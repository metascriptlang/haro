import { Accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, ChromeStatusIcon, ChromeStatusText, HaroSurface,
	ProgramState, ResumeView, SidebarAgent, SidebarHost, SidebarPane,
	SidebarSession, SidebarTab, CHROME_ALERT, CHROME_IDLE, CHROME_LIVE,
	CHROME_MUTED, ICON_BRANCH, ICON_MONITOR, ICON_SERVER, ICON_SETTINGS,
	SIDEBAR_RAIL_WIDTH, counted, machineName, sidebarPixels, sidebarRailed,
} from "../../../../surface/surface";

const STATUS_ITEM_GAP: float64 = 16;
export const ICON_GLYPH_RISE: float64 = 1;

export struct StatusLine {
	machine: string;
	branch: string;
	agents: string;
	needs: string;
}

function focusedBranch(tab: SidebarTab | null): string {
	if (tab === null) { return ""; }
	const pane = tab.panes.find((p: SidebarPane): boolean => p.focused);
	return pane === null ? "" : pane.branch;
}

function needsText(agents: SidebarAgent[]): string {
	const needs = agents.filter((a: SidebarAgent): boolean =>
		a.state == ProgramState.Blocked ||
		a.state == ProgramState.Error).length as int32;
	return needs > 0 ? `${needs} ${needs == 1 ? "needs" : "need"} you` : "";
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
		line.branch = focusedBranch(
			session.tabs.find((t: SidebarTab): boolean => t.active),
		);
	}
	line.agents = counted(host.agents.length as int32, "agent", "agents");
	line.needs = needsText(host.agents);
	return line;
}

export function StatusLabel(props: {
	icon: Accessor<string>;
	text: Accessor<string>;
}): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		flexShrink: 1, minWidth: 0, marginRight: STATUS_ITEM_GAP }}>
		<View style={{ marginRight: 6, flexShrink: 0 }}>
			<ChromeStatusIcon icon={props.icon()} color={CHROME_MUTED} />
		</View>
		<ChromeStatusText spans={[
			{ text: props.text(), style: { color: CHROME_MUTED } },
		]} />
	</View>;
}

export function FooterButton(props: {
	icon: string;
	label: string;
	size: Accessor<float64>;
	activate: () => void;
}): NeonNode {
	return <View style={{ width: props.size(), height: props.size(),
		alignItems: "center", justifyContent: "center", flexShrink: 0 }}
		accessible={true} accessibilityRole="button"
		accessibilityLabel={props.label}
		onPointerDown={(e: NeonEvent): void => {
			if (e.button == 1) { props.activate(); }
		}}>
		<ChromeStatusIcon icon={props.icon} color={CHROME_MUTED} />
	</View>;
}

export function AddMachineButton(props: {
	haro: HaroSurface;
	size: Accessor<float64>;
}): NeonNode {
	return <FooterButton icon={ICON_SERVER} label="Add machine"
		size={props.size()} activate={(): void => {
			props.haro.run({ kind: AppCommandKind.AddHost });
		}} />;
}

export function SettingsButton(props: {
	haro: HaroSurface;
	size: Accessor<float64>;
}): NeonNode {
	return <FooterButton icon={ICON_SETTINGS} label="Settings"
		size={props.size()} activate={(): void => {
			props.haro.run({ kind: AppCommandKind.OpenConfig });
		}} />;
}

export function resumeText(r: ResumeView): string {
	return r.on
		? `Resume on · ${counted(r.sessions, "session", "sessions")}`
		: "Resume off";
}

export function ResumeLabel(props: {
	resume: Accessor<ResumeView>;
}): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		flexShrink: 1, minWidth: 0, marginRight: STATUS_ITEM_GAP }}>
		<View style={{ width: 7, height: 7, borderRadius: 3.5, marginRight: 6,
			flexShrink: 0,
			backgroundColor: props.resume().on ? CHROME_LIVE : CHROME_IDLE }} />
		<ChromeStatusText spans={[
			{ text: resumeText(props.resume()), style: { color: CHROME_MUTED } },
		]} />
	</View>;
}

export function AgentsSummary(props: {
	line: Accessor<StatusLine>;
}): NeonNode {
	return <Show when={props.line().agents != ""}>
		<View style={{ flexDirection: "row", alignItems: "center",
			flexShrink: 1, minWidth: 0 }}>
			<View style={{ width: 6, height: 6, borderRadius: 3, marginRight: 6,
				flexShrink: 0, backgroundColor: CHROME_IDLE }} />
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
	const compact = (): boolean => !h.sidebarShown() ||
		sidebarRailed(h.sidebarCols(), h.metrics.cellWidth());
	const buttonSize = (): float64 => compact() ? 18 : 22;
	return <View style={{
		height: 28, flexShrink: 0, flexDirection: "row", alignItems: "center",
		paddingTop: ICON_GLYPH_RISE, paddingRight: 12, overflow: "hidden",
		backgroundColor: h.theme().background,
	}}>
		<View style={{ flexDirection: "row", alignItems: "center",
			justifyContent: "flex-end", flexShrink: 0, gap: 2,
			paddingHorizontal: compact() ? 3 : 10,
			width: compact() ? SIDEBAR_RAIL_WIDTH
				: sidebarPixels(h.sidebarCols(), h.metrics.cellWidth()) }}>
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
