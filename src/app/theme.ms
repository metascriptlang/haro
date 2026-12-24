import { Style } from "../../../neon/src/render/style";
import { Rgb } from "../vt/color";
import { hexOf } from "./colorText";

export const CURSOR_TEXT: Rgb | null = null;
export const GLITCH_RED: Rgb = { r: 255, g: 40, b: 90 };
export const GLITCH_CYAN: Rgb = { r: 0, g: 230, b: 255 };

export const CHROME_FONT_FAMILY = "Haro UI";
export const ICON_FONT_FAMILY = "Haro Icons";
export const WINDOW_ICON_FONT_FAMILY = "Haro Window Icons";
export const CHROME_BACKGROUND = "#101114";
export const CHROME_PANEL = "#17191d";
export const CHROME_BORDER = "#2b3036";
export const CHROME_HAIRLINE = "rgba(255, 255, 255, 0.16)";
export const CHROME_DIVIDER = "rgba(255, 255, 255, 0.06)";
export const CHROME_SELECTED = "#252a30";
export const CHROME_FOREGROUND = "#bfc6d0";
export const CHROME_MUTED = "#747d89";
export const CHROME_STRONG = "#e6e8ec";
export const CHROME_ALERT = "#e07a5f";
export const CHROME_BUSY = "#e4bf7a";
export const CHROME_DONE = "#96b2d7";
export const CHROME_IDLE = "#696a6d";
export const CHROME_LIVE = "#4caf7a";

export function chromeBackground(background: Rgb): string {
	const shade: Rgb = {
		r: ((background.r as int32) * 7 / 10) as uint8,
		g: ((background.g as int32) * 7 / 10) as uint8,
		b: ((background.b as int32) * 7 / 10) as uint8,
	};
	return shade.hexOf();
}

test "chrome is a darker shade of the configured terminal background" {
	assert chromeBackground({ r: 23, g: 25, b: 29 }) == CHROME_BACKGROUND;
	assert chromeBackground({ r: 0, g: 0, b: 0 }) == "#000000";
	assert chromeBackground({ r: 255, g: 255, b: 255 }) == "#b2b2b2";
}

export const NOTICE_BACKGROUND = "#5c1f24";
const NOTICE_TEXT = "#ffffff";
export const NOTICE_PADDING: float64 = 8;
export const NOTICE_RADIUS: float64 = 4;
export const CARD_RADIUS: float64 = 10;

export const SCRIM = "#000000";
export const SCRIM_OPACITY: float64 = 0.62;

export const DIALOG_PADDING: float64 = 16;
export const DIALOG_GAP: float64 = 12;
export const DIALOG_RADIUS: float64 = 6;
export const DIALOG_BORDER = "#3f3f3f";
export const DIALOG_SHADOW = "0 8px 24px rgba(0, 0, 0, 0.55)";
export const DIALOG_CARD = "#1c1c1c";
export const DIALOG_WELL = "#0c0c0c";
export const DIALOG_WELL_PADDING: float64 = 8;

const TEXT = "#cccccc";
const WARNING = "#f9f1a5";
const DIM = "#7a7a7a";
const ON_PRIMARY = "#0c0c0c";

export const TITLE_STYLE: Style = { color: WARNING, fontWeight: "bold" };
export const BODY_STYLE: Style = { color: TEXT };
export const DIM_STYLE: Style = { color: DIM };
export const NOTICE_STYLE: Style = { color: NOTICE_TEXT };

export struct ButtonLook {
	background: string;
	heldBackground: string;
	text: Style;
	radius: float64;
}

export const PRIMARY_BUTTON: ButtonLook = {
	background: "#cccccc",
	heldBackground: "#ffffff",
	text: { color: ON_PRIMARY, fontWeight: "bold" },
	radius: 4,
};

export const SECONDARY_BUTTON: ButtonLook = {
	background: "#2d2d2d",
	heldBackground: "#454545",
	text: { color: TEXT },
	radius: 4,
};
