import {
	GhosttyPointTag,
	GhosttyTerminal,
	GhosttyTerminalData,
	GhosttyTerminalScreen,
	GhosttyTrackedGridRef,
	ghostty_tracked_grid_ref_free,
	ghostty_tracked_grid_ref_has_value,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import { Effects, TrackedAnchor } from "./effectState";
import { ok, terminalGet, vtTrack } from "./vtNative";

export const ANCHOR_CAP = 1024;

function dropLostAnchors(this e: Effects): void {
	let kept: Vec<TrackedAnchor> = [];
	for (const a of e.anchors) {
		if (ghostty_tracked_grid_ref_has_value(a.tracked)) {
			kept.push(a);
		} else {
			ghostty_tracked_grid_ref_free(a.tracked);
		}
	}
	e.anchors = kept;
}

function onPrimaryScreen(terminal: GhosttyTerminal): boolean {
	let screen = GhosttyTerminalScreen.GHOSTTY_TERMINAL_SCREEN_ALTERNATE;
	const key = GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN;
	return ok(terminalGet(terminal, key, screen)) &&
		screen == GhosttyTerminalScreen.GHOSTTY_TERMINAL_SCREEN_PRIMARY;
}

export function anchorCursor(
	this e: Effects,
	terminal: GhosttyTerminal,
): int32 {
	const id = e.nextAnchor;
	e.nextAnchor += 1;
	e.dropLostAnchors();
	let x: uint16 = 0;
	let y: uint16 = 0;
	let tracked: GhosttyTrackedGridRef;
	const active = GhosttyPointTag.GHOSTTY_POINT_TAG_ACTIVE;
	const placed =
		onPrimaryScreen(terminal) &&
		ok(
			terminalGet(
				terminal,
				GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_CURSOR_X,
				x,
			),
		) &&
		ok(
			terminalGet(
				terminal,
				GhosttyTerminalData.GHOSTTY_TERMINAL_DATA_CURSOR_Y,
				y,
			),
		) &&
		ok(vtTrack(terminal, active, x as int32, y as int32, tracked));
	if (!placed) { return id; }
	if (e.anchors.length >= ANCHOR_CAP) {
		ghostty_tracked_grid_ref_free(e.anchors.shift().tracked);
	}
	e.anchors.push({ id: id, tracked: tracked });
	return id;
}

export function anchorIndex(this e: Effects, id: int32): int32 {
	let low = 0;
	let high = e.anchors.length as int32;
	while (low < high) {
		const mid = (low + high) >> 1;
		if (e.anchors[mid].id < id) {
			low = mid + 1;
		} else {
			high = mid;
		}
	}
	return low < (e.anchors.length as int32) && e.anchors[low].id == id
		? low
		: -1;
}

export function freeAnchors(this e: Effects): void {
	for (const a of e.anchors) { ghostty_tracked_grid_ref_free(a.tracked); }
	e.anchors = [];
}
