import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, ChromeIcon, ChromeText, HaroSurface, CHROME_FOREGROUND,
	CHROME_MUTED, ICON_PANEL_LEFT, SIDEBAR_RAIL_WIDTH, sidebarPixels,
	sidebarRailed,
} from "../../../../surface/surface";
import { PANE_MARGIN, paneGutter } from "./paneGeometry";
import { TAB_HEIGHT } from "./tab";
import { TabBar } from "./tabBar";
import { stripPress } from "./titleStrip";
import { WindowButtons, windowButtonsWidth } from "./windowButtons";

export const EDGE: float64 = 14;
const ICON_COLUMN: float64 = 16;
const ICON_GAP: float64 = 8;
const TOGGLE_WIDTH: float64 = 24;
const TOGGLE_GAP: float64 = 8;

export function SidebarToggle(props: { haro: HaroSurface }): NeonNode {
	return <View style={{ width: TOGGLE_WIDTH, height: 24, alignItems: "center",
		justifyContent: "center", flexShrink: 0 }}
		onPointerDown={(e: NeonEvent): void => {
			if (e.button == 1) {
				props.haro.run({ kind: AppCommandKind.ToggleSidebar });
			}
		}}>
		<ChromeIcon icon={ICON_PANEL_LEFT} color={CHROME_MUTED} />
	</View>;
}

export function Brand(): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		flexGrow: 1, minWidth: 0 }}>
		<View style={{ width: ICON_COLUMN, marginRight: ICON_GAP, flexShrink: 0,
			alignItems: "center" }}>
			<ChromeText text="◈" color={CHROME_FOREGROUND} />
		</View>
		<View style={{ flexGrow: 1, minWidth: 0 }}>
			<ChromeText text="Haro" color={CHROME_FOREGROUND} />
		</View>
	</View>;
}

function gridPixels(h: HaroSurface): float64 {
	const frame = h.frame();
	if (frame.layout.cols <= 0) { return 0; }
	return frame.layout.cols * h.metrics.cellWidth() + 2 * frame.inset +
		paneGutter(h);
}

function barHeight(titleBar: float64): float64 {
	return titleBar > 0
		? Math.max(titleBar, TAB_HEIGHT) : TAB_HEIGHT + 2 * PANE_MARGIN;
}

export function TopBar(props: {
	haro: HaroSurface;
	brand?: (() => NeonNode) | null;
	leftSidebar?: () => boolean;
	buttonsInCorner?: boolean;
}): NeonNode {
	const h = props.haro;
	const brand = props.brand ?? ((): NeonNode => <Brand />);
	const lead = (): float64 => h.titleBar().leading + EDGE;
	const gridWidth = (): float64 =>
		h.sidebarShown() && (props.leftSidebar?.() ?? true)
			? Math.max(0, gridPixels(h) - windowButtonsWidth(h)) : 0;
	const leadingWidth = (): float64 => {
		const controls = lead() + TOGGLE_WIDTH + TOGGLE_GAP;
		if (gridWidth() > 0) { return controls; }
		const sidebar = h.sidebarShown()
			? sidebarPixels(h.sidebarCols(), h.metrics.cellWidth())
			: SIDEBAR_RAIL_WIDTH;
		return Math.max(controls, sidebar);
	};
	const strip = stripPress(h);
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: barHeight(h.titleBar().height), flexShrink: 0,
		backgroundColor: h.theme().background }}>
		<View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0,
			alignSelf: "stretch", paddingLeft: lead(), paddingRight: TOGGLE_GAP,
			flexGrow: gridWidth() > 0 ? 1 : 0,
			width: leadingWidth() }}>
			<View style={{ flexDirection: "row", alignItems: "center",
				alignSelf: "stretch", flexGrow: 1, minWidth: 0 }}
				onPointerDown={strip.down} onPointerUp={strip.up}>
				<Show when={h.sidebarShown() &&
					!sidebarRailed(h.sidebarCols(), h.metrics.cellWidth())}>
					{brand()}
				</Show>
			</View>
			<SidebarToggle haro={h} />
		</View>
		<TabBar haro={h} gridWidth={gridWidth} />
		{props.buttonsInCorner === true
			? <View style={{ width: windowButtonsWidth(h), flexShrink: 0,
				alignSelf: "stretch" }}
				onPointerDown={strip.down} onPointerUp={strip.up} />
			: <WindowButtons haro={h} />}
	</View>;
}
