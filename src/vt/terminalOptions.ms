import {
	GhosttyTerminal,
	GhosttyTerminalModeConfig,
	GhosttyTerminalOption,
	GhosttyTrackedGridRef,
	size_t,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import {
	MODE_CURSOR_BLINKING,
	MODE_GRAPHEME_CLUSTER,
	checked,
	ghosttyColor,
	modeOn,
	terminalSet,
	vtTopTrack,
} from "./vtNative";
import { Rgb, VtError } from "./vtTypes";

export const SCROLLBACK_LINES: int64 = 10000;
const SCROLLBACK_MAX_BYTES: uint64 = 50000000;

export function applyColors(
	terminal: GhosttyTerminal,
	fg: Rgb,
	bg: Rgb,
): Result<void, VtError> {
	let f = fg.ghosttyColor();
	let b = bg.ghosttyColor();
	const fgOption = GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND;
	const bgOption = GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND;
	try checked(terminalSet(terminal, fgOption, f), VtError.WriteFailed);
	try checked(terminalSet(terminal, bgOption, b), VtError.WriteFailed);
	return Result.ok(null);
}

export function setMode(
	terminal: GhosttyTerminal,
	mode: uint16,
	on: boolean,
): Result<void, VtError> {
	let kept: GhosttyTerminalModeConfig = { mode: mode, value: on };
	const option = GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_MODE;
	return checked(terminalSet(terminal, option, kept), VtError.WriteFailed);
}

// libghostty has no reset default for the blink mode: a full reset (RIS)
// leaves a steady cursor.
function applyBlinkDefault(
	terminal: GhosttyTerminal,
	on: boolean,
): Result<void, VtError> {
	let blink = on;
	const option =
		GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_DEFAULT_CURSOR_BLINK;
	try setMode(terminal, MODE_CURSOR_BLINKING, on);
	return checked(terminalSet(terminal, option, blink), VtError.WriteFailed);
}

function applyGraphemeWidth(terminal: GhosttyTerminal): Result<void, VtError> {
	let mode: GhosttyTerminalModeConfig = {
		mode: MODE_GRAPHEME_CLUSTER,
		value: true,
	};
	const option = GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_MODE_DEFAULT;
	return checked(terminalSet(terminal, option, mode), VtError.WriteFailed);
}

const CONTINUATION_MAX_BYTES: size_t = 1048576;

function trackContinuation(terminal: GhosttyTerminal): Result<void, VtError> {
	let limit = CONTINUATION_MAX_BYTES;
	const option =
		GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_CONTINUATION_MAX_BYTES;
	try checked(terminalSet(terminal, option, limit), VtError.WriteFailed);
	return Result.ok(null);
}

export function applyScrollback(
	terminal: GhosttyTerminal,
	lines: int64,
): Result<void, VtError> {
	if (lines < 0) { return Result.err(VtError.ScrollbackInvalid); }
	let bytes = SCROLLBACK_MAX_BYTES;
	let kept = lines as uint64;
	const bytesOption =
		GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES;
	const linesOption =
		GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES;
	try checked(terminalSet(terminal, bytesOption, bytes), VtError.WriteFailed);
	try checked(terminalSet(terminal, linesOption, kept), VtError.WriteFailed);
	return Result.ok(null);
}

export function configure(
	terminal: GhosttyTerminal,
	restored: boolean,
	out anchor: GhosttyTrackedGridRef,
): Result<void, VtError> {
	try checked(vtTopTrack(terminal, anchor), VtError.AnchorFailed);
	try applyColors(terminal, { r: 255, g: 255, b: 255 }, { r: 0, g: 0, b: 0 });
	const blinking = try modeOn(terminal, MODE_CURSOR_BLINKING);
	const graphemes = try modeOn(terminal, MODE_GRAPHEME_CLUSTER);
	try applyBlinkDefault(terminal, true);
	try applyGraphemeWidth(terminal);
	if (restored) {
		try setMode(terminal, MODE_CURSOR_BLINKING, blinking);
		try setMode(terminal, MODE_GRAPHEME_CLUSTER, graphemes);
	}
	try applyScrollback(terminal, SCROLLBACK_LINES);
	try trackContinuation(terminal);
	return Result.ok(null);
}
