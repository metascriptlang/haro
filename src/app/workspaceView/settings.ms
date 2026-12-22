import {
	Config,
	DividerStyle,
	PaneTitle,
	SidebarSide,
} from "../../config/config";
import { parse } from "../../config/parse";
import { SettingsView } from "../../surface/surface";
import { Rgb } from "../../vt/color";
import { hexOf } from "../colorText";

function dividerStyleName(style: DividerStyle): string {
	return match (style) {
		DividerStyle.Cell => "cell",DividerStyle.Line => "line",
	};
}

function paneTitleName(title: PaneTitle): string {
	return match (title) {PaneTitle.Border => "border",PaneTitle.None => "none",};
}

function sidebarSideName(side: SidebarSide): string {
	return match (side) {
		SidebarSide.Left => "left",SidebarSide.Right => "right",
	};
}

export function settingsOf(c: Config): SettingsView {
	return {
		fontFamily: [...c.fontFamily],
		fontSize: c.fontSize,
		padding: c.padding,
		foreground: c.foreground.hexOf(),
		background: c.background.hexOf(),
		palette: c.palette.map((colour: Rgb): string => colour.hexOf()),
		cursor: {
			glitch: c.cursor.glitch,
			trail: c.cursor.trail,
			dust: c.cursor.dust,
		},
		dividerStyle: dividerStyleName(c.dividerStyle),
		dividerColor: c.dividerColor?.hexOf() ?? null,
		focusedDividerColor: c.focusedDividerColor?.hexOf() ?? null,
		paneGap: c.paneGap,
		paneTitle: paneTitleName(c.paneTitle),
		sidebarPosition: sidebarSideName(c.sidebarPosition),
		sidebarVisible: c.sidebarVisible,
		sidebarWidth: c.sidebarWidth,
	};
}

function settingsFrom(json: string): SettingsView {
	const c = parse(json);
	if (!c.ok) {
		throw new Error(c.error);
	}
	return settingsOf(c.value);
}

test "a view's settings name each choice as the config gave it" {
	for (const name of ["cell", "line"]) {
		assert settingsFrom(`{"dividerStyle":"${name}"}`).dividerStyle ==
			name, name;
	}
	for (const name of ["border", "none"]) {
		assert settingsFrom(`{"paneTitle":"${name}"}`).paneTitle == name, name;
	}
	for (const name of ["left", "right"]) {
		assert settingsFrom(`{"sidebarPosition":"${name}"}`).sidebarPosition ==
			name, name;
	}
}

test "a view's settings give a colour as hex, and one the config leaves out as null" {
	const s = settingsFrom(`{"dividerColor":"#0a0b0c"}`);
	assert s.dividerColor == "#0a0b0c", s.dividerColor ?? "null";
	assert s.focusedDividerColor === null;
}
