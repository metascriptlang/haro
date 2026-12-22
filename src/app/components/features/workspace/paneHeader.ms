import {
	Accessor, createSignal,
} from "../../../../../../neon/src/core/signal";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	Pressable, View,
} from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AgentStatus, AppCommand, AppCommandKind, Axis,
	ChromeClippedTitle, ChromeIcon, ChromeSmallIcon, HaroSurface, HostPane,
	ProgramState, SidebarAgent, SidebarHost, CHROME_FOREGROUND, CHROME_MUTED,
	CHROME_SELECTED, CHROME_STRONG, ICON_CLOSE, ICON_SPLIT_DOWN,
	ICON_SPLIT_RIGHT, ICON_TERMINAL, ICON_UNZOOM, ICON_ZOOM, shownPath,
} from "../../../../surface/surface";

export struct PaneLabel {
	title: string;
	path: string;
	reported: boolean;
	state: ProgramState;
	app: string;
}

export function paneLabelOf(h: HaroSurface, at: HostPane): PaneLabel {
	const label: PaneLabel = {
		title: "Terminal", path: "", reported: false, state: ProgramState.Idle,
		app: "",
	};
	const host = h.hosts().find((x: SidebarHost): boolean =>
		x.id == (at.host as int32));
	if (host === null) { return label; }
	for (const tab of host.tabs) {
		for (const pane of tab.panes) {
			if (pane.id != (at.pane as int32)) { continue; }
			const agent = host.agents.find((a: SidebarAgent): boolean =>
				a.pane == pane.id);
			return {
				title: agent !== null && agent.app != "" ? agent.app
					: pane.title == "" ? "Terminal" : pane.title,
				path: shownPath(pane.cwd, host.home), reported: agent !== null,
				state: agent?.state ?? ProgramState.Idle, app: agent?.app ?? "",
			};
		}
	}
	return label;
}

export function HeaderButton(props: {
	haro: HaroSurface;
	icon: Accessor<string>;
	command: AppCommand;
}): NeonNode {
	const [hot, setHot] = createSignal<boolean>(false);
	return <Pressable
		style={{ marginLeft: 2, padding: 3, borderRadius: 4, flexShrink: 0,
			backgroundColor: hot() ? CHROME_SELECTED : "transparent" }}
		onHoverIn={(e: NeonEvent): void => { setHot(true); }}
		onHoverOut={(e: NeonEvent): void => { setHot(false); }}>
		<View onPointerDown={(e: NeonEvent): void => {
			if (e.button != 1 && e.button != 3) { return; }
			e.stopPropagation();
			props.haro.run(props.command);
		}}>
			<ChromeIcon icon={props.icon()}
				color={hot() ? CHROME_STRONG : CHROME_MUTED} />
		</View>
	</Pressable>;
}

export function PaneIcon(props: { haro: HaroSurface; at: HostPane }): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <View style={{ marginRight: 6, flexShrink: 0 }}>
		<Show when={label().reported} fallback={
			<ChromeSmallIcon icon={ICON_TERMINAL} color={CHROME_FOREGROUND} />}>
			<AgentIcon app={label().app} small={true} />
		</Show>
	</View>;
}

export function PaneTitle(props: {
	haro: HaroSurface;
	at: HostPane;
	showPath?: boolean;
}): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <ChromeClippedTitle spans={(props.showPath ?? true) ? [
		{ text: label().title, style: { color: CHROME_STRONG } },
		{ text: `   ${label().path}`, style: { color: CHROME_MUTED } },
	] : [{ text: label().title, style: { color: CHROME_STRONG } }]} />;
}

export function PaneState(props: {
	haro: HaroSurface;
	at: HostPane;
	showLabel?: boolean;
}): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <Show when={label().reported && label().state != ProgramState.Idle}>
		<AgentStatus state={label().state} showLabel={props.showLabel ?? true} />
	</Show>;
}

export function PaneButtons(props: {
	haro: HaroSurface;
	at: HostPane;
}): NeonNode {
	const h = props.haro;
	const at = props.at;
	return <View style={{ flexDirection: "row", flexShrink: 0, paddingTop: 1 }}>
		<HeaderButton haro={h} icon={ICON_SPLIT_RIGHT} command={{
			kind: AppCommandKind.SplitPane, axis: Axis.SideBySide,
			before: false, pane: at,
		}} />
		<HeaderButton haro={h} icon={ICON_SPLIT_DOWN} command={{
			kind: AppCommandKind.SplitPane, axis: Axis.Stacked,
			before: false, pane: at,
		}} />
		<HeaderButton haro={h}
			icon={h.frame().layout.zoomed ? ICON_UNZOOM : ICON_ZOOM}
			command={{ kind: AppCommandKind.ZoomPane, pane: at }} />
		<HeaderButton haro={h} icon={ICON_CLOSE}
			command={{ kind: AppCommandKind.ClosePane, pane: at }} />
	</View>;
}

export function PaneHeader(props: {
	haro: HaroSurface;
	at: HostPane;
	hovered?: Accessor<boolean>;
}): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		flexGrow: 1, minWidth: 0, overflow: "hidden", paddingRight: 8 }}>
		<PaneIcon haro={props.haro} at={props.at} />
		<PaneTitle haro={props.haro} at={props.at} />
		<PaneState haro={props.haro} at={props.at} />
		<Show when={props.hovered?.() ?? true}>
			<PaneButtons haro={props.haro} at={props.at} />
		</Show>
	</View>;
}
