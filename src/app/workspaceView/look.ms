import {
	Config,
	DividerStyle as ConfigDivider,
	PaneCwd,
	PaneTitle,
	SidebarSide,
} from "../../config/config";
import { DividerCells, PaneId } from "../../workspace/tree";
import { chromeBackground } from "../theme";
import { hexOf } from "../colorText";
import { NewPaneCwd } from "../panes";
import {
	DividerStyle,
	FrameLayout,
} from "../components/features/workspace/frameLayout";
import {
	DEFAULT_FRAME_LOOK,
	FrameLook,
} from "../components/features/workspace/paneFrame";

const START_COLS: int32 = 80;
const START_ROWS: int32 = 24;
const DIVIDER_GREY: int32 = 239;
const BRIGHT_BLACK: int32 = 8;
const DIM_FALLBACK = "#7a7a7a";

export struct Chrome {
	background: string;
	foreground: string;
	accent: string;
	dim: string;
	sidebarCols: int32;
	sidebarLeft: boolean;
}

function paletteHex(c: Config, index: int32, fallback: string): string {
	return index < c.palette.length ? c.palette[index].hexOf() : fallback;
}

function dividerHex(c: Config): string {
	const given = c.dividerColor;
	return given !== null
		? given.hexOf()
		: paletteHex(c, DIVIDER_GREY, DEFAULT_FRAME_LOOK.divider);
}

function focusedDividerHex(c: Config): string {
	return c.focusedDividerColor?.hexOf() ?? DEFAULT_FRAME_LOOK.focusedDivider;
}

export function lookOf(c: Config): FrameLook {
	return {
		style: match (c.dividerStyle) {
			ConfigDivider.Cell => DividerStyle.Cell,
			ConfigDivider.Line => DividerStyle.Line,
		},
		gapPixels: c.paneGap,
		divider: dividerHex(c),
		focusedDivider: focusedDividerHex(c),
		headers: c.paneTitle == PaneTitle.Border,
	};
}

export function chromeOf(c: Config): Chrome {
	return {
		background: chromeBackground(c.background),
		foreground: c.foreground.hexOf(),
		accent: focusedDividerHex(c),
		dim: paletteHex(c, BRIGHT_BLACK, DIM_FALLBACK),
		sidebarCols: c.sidebarWidth as int32,
		sidebarLeft: c.sidebarPosition == SidebarSide.Left,
	};
}

export function newPaneCwdOf(c: Config): NewPaneCwd {
	return match (c.newPaneCwd) {
		PaneCwd.Focused => NewPaneCwd.Origin,
		PaneCwd.Start => NewPaneCwd.Start,
	};
}

export function emptyFrame(divider: DividerCells): FrameLayout {
	return {
		cols: START_COLS,
		rows: START_ROWS,
		divider,
		focused: 0 as PaneId,
		zoomed: false,
		panes: [],
		lines: [],
		segments: [],
		titles: [],
	};
}
