import {
	GhosttyColorScheme,
	GhosttyDeviceAttributes,
	GhosttyRenderState,
	GhosttySizeReportSize,
	GhosttyString,
	GhosttyTerminal,
	GhosttyTerminalData,
	GhosttyTerminalDesktopNotification,
	GhosttyTerminalOption,
	ghostty_render_state_update,
	ghostty_terminal_set,
	size_t,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import { Handle } from "std/ffi";
import { Effects, effectsAt, fresh } from "./effectState";
import { programStatus } from "./programEffects";
import {
	GHOSTTY_DA_CONFORMANCE_LEVEL_2,
	GHOSTTY_DA_DEVICE_TYPE_VT220,
	GHOSTTY_DA_FEATURE_ANSI_COLOR,
	GHOSTTY_DA_FEATURE_CLIPBOARD,
	ok,
	pushAll,
	terminalGet,
	unset,
	vtEffectsWire,
} from "./vtNative";
import { VtError } from "./vtTypes";
import { boundedText } from "./wellFormed";

export function openEffects(
	terminal: GhosttyTerminal,
	state: GhosttyRenderState,
): Result<Effects, VtError> {
	const e = Effects.fresh(state);
	if (vtEffectsWire(terminal, Handle.borrow(e).ptr) != 0 ||
		!ok(ghostty_terminal_set(terminal,
			GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS,
			programStatus as Ptr<void>))) {
		closeEffects(terminal);
		return Result.err(VtError.EffectsWireFailed);
	}
	return Result.ok(e);
}

export function closeEffects(terminal: GhosttyTerminal): Result<void, VtError> {
	const cleared = unset(terminal,
		GhosttyTerminalOption.GHOSTTY_TERMINAL_OPT_PROGRAM_STATUS, null);
	const old = vtEffectsWire(terminal, null);
	if (!ok(cleared) || old != 0) { return Result.err(VtError.WriteFailed); }
	return Result.ok(null);
}

@exportName("haroVtWritePty")
function writePty(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	bytes: Readonly<Ptr<uint8>>,
	n: size_t,
): void {
	pushAll(effectsAt(effects).replies, bytes[0..n]);
}

@exportName("haroVtBell")
function bell(terminal: GhosttyTerminal, effects: Ptr<void>): void {
	effectsAt(effects).events.bells += 1;
}

@exportName("haroVtTitleChanged")
function titleChanged(terminal: GhosttyTerminal, effects: Ptr<void>): void {
	effectsAt(effects).events.titleChanged = true;
}

@exportName("haroVtPwdChanged")
function pwdChanged(terminal: GhosttyTerminal, effects: Ptr<void>): void {
	const e = effectsAt(effects);
	e.events.pwdChanged = true;
	e.events.metadataChanged = true;
	e.directoryRevision += 1;
}

@exportName("haroVtRenderHold")
function renderHold(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	held: boolean,
): void {
	const e = effectsAt(effects);
	if (!held) {
		e.heldSinceMs = null;
		return;
	}
	if (!ok(ghostty_render_state_update(e.state, terminal))) {
		e.holdFailed = true;
		return;
	}
	e.heldSinceMs = performance.now();
}

const XTVERSION_NAME: cstring = "haro";
const XTVERSION_NAME_BYTES = "haro".length;

@exportName("haroVtDeviceAttributes")
function deviceAttributes(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	out da: GhosttyDeviceAttributes,
): boolean {
	da = {
		primary: {
			conformance_level: GHOSTTY_DA_CONFORMANCE_LEVEL_2,
			num_features: 2,
		},
		secondary: {
			device_type: GHOSTTY_DA_DEVICE_TYPE_VT220,
			firmware_version: 10,
		},
	};
	da.primary.features[0] = GHOSTTY_DA_FEATURE_ANSI_COLOR;
	da.primary.features[1] = GHOSTTY_DA_FEATURE_CLIPBOARD;
	return true;
}

@exportName("haroVtSize")
function sizeReport(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	out size: GhosttySizeReportSize,
): boolean {
	let cols: uint16 = 0;
	let rows: uint16 = 0;
	let width: uint32 = 0;
	let height: uint32 = 0;
	const read =
		ok(
			terminalGet(
				terminal,
				GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_COLS,
				cols,
			),
		) &&
		ok(
			terminalGet(
				terminal,
				GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_ROWS,
				rows,
			),
		) &&
		ok(
			terminalGet(
				terminal,
				GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_WIDTH_PX,
				width,
			),
		) &&
		ok(
			terminalGet(
				terminal,
				GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_HEIGHT_PX,
				height,
			),
		) &&
		cols > 0 &&
		rows > 0;
	size = {
		rows: rows,
		columns: cols,
		cell_width: read ? width / (cols as uint32) : 0,
		cell_height: read ? height / (rows as uint32) : 0,
	};
	return read;
}

@exportName("haroVtColorScheme")
function colorScheme(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	out scheme: GhosttyColorScheme,
): boolean {
	scheme = effectsAt(effects).dark
		? GhosttyColorScheme.GHOSTTY_COLOR_SCHEME_DARK
		: GhosttyColorScheme.GHOSTTY_COLOR_SCHEME_LIGHT;
	return true;
}

@exportName("haroVtXtversion")
function xtversion(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
): GhosttyString {
	const name: GhosttyString = {
		ptr: XTVERSION_NAME as Ptr<uint8>,
		len: XTVERSION_NAME_BYTES as size_t,
	};
	return name;
}

export const NOTIFICATION_TITLE_BYTES = 256;
export const NOTIFICATION_BODY_BYTES = 1024;

@exportName("haroVtDesktopNotification")
function desktopNotification(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	notification: Readonly<Ptr<GhosttyTerminalDesktopNotification>>,
): void {
	const hasBody =
		notification.size >= (sizeof GhosttyTerminalDesktopNotification as size_t);
	effectsAt(effects).events.notifications.push({
		title: boundedText(notification.title, NOTIFICATION_TITLE_BYTES),
		body: hasBody
			? boundedText(notification.body, NOTIFICATION_BODY_BYTES)
			: "",
	});
}
