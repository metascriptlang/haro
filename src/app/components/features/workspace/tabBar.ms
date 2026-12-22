import { Accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	ForKeyedBy, Show,
} from "../../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, ChromeIcon, HaroSurface, HostId, SidebarHost, CHROME_MUTED,
	ICON_PLUS,
} from "../../../../surface/surface";
import { PANE_MARGIN, paneGutter } from "./paneGeometry";
import { TAB_HEIGHT, Tab } from "./tab";
import { TabItem, TabOf, tabsOf } from "./tabItem";
import { WindowDragArea } from "./titleStrip";

function tabKey(t: TabItem): int64 {
	return (t.at.host as int64) * 2147483648 + (t.at.tab as int64);
}

export function TabList(props: {
	haro: HaroSurface;
	children: (tab: TabOf) => NeonNode;
}): NeonNode {
	return <View style={{ flexShrink: 1, minWidth: 0, flexDirection: "row",
		overflow: "hidden" }}>
		<ForKeyedBy each={tabsOf(props.haro.hosts())} usesIndex={false}
			keyed={tabKey}>
			{(item: TabOf): NeonNode => props.children(item)}
		</ForKeyedBy>
	</View>;
}

function shownLiveHost(h: HaroSurface): SidebarHost | null {
	return h.hosts().find((x: SidebarHost): boolean => x.shown && x.live);
}

export function NewTabButton(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	return <Show when={shownLiveHost(h) !== null}>
		<View style={{ width: 24, height: 24, flexShrink: 0,
			alignItems: "center", justifyContent: "center" }}
			onPointerDown={(e: NeonEvent): void => {
				if (e.button != 1) { return; }
				const host = shownLiveHost(h);
				if (host === null) { return; }
				h.run({ kind: AppCommandKind.NewTab, host: host.id as HostId });
			}}>
			<ChromeIcon icon={ICON_PLUS} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function TabBar(props: {
	haro: HaroSurface;
	gridWidth?: () => float64;
}): NeonNode {
	const h = props.haro;
	const basis = (): float64 => props.gridWidth?.() ?? 0;
	const gutter = (): float64 =>
		basis() > 0 || !h.sidebarShown() ? paneGutter(h) : PANE_MARGIN;
	return <View style={{
		flexDirection: "row", alignItems: "center", height: TAB_HEIGHT,
		flexGrow: basis() > 0 ? 0 : 1, flexShrink: 1, flexBasis: basis(),
		minWidth: 0, paddingLeft: h.frame().inset,
		paddingRight: h.frame().inset + gutter(),
		backgroundColor: h.theme().background,
	}}>
		<TabList haro={h}>
			{(tab: TabOf): NeonNode => <Tab haro={h} tab={tab} />}
		</TabList>
		<WindowDragArea haro={h} />
		<NewTabButton haro={h} />
	</View>;
}
