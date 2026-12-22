import {
	GhosttyRenderState,
	GhosttyTrackedGridRef,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import { Handle } from "std/ffi";
import { ProgramReports, create } from "./programStatus";
import { VtEvents, noEvents } from "./vtEvents";

const HOLD_LIMIT_MS: float64 = 1000;

export struct Running {
	command: string;
	startedMs: float64;
	prompt: int32 | null;
	output: int32;
}

export struct TrackedAnchor {
	id: int32;
	tracked: GhosttyTrackedGridRef;
}

export interface Effects {
	state: GhosttyRenderState;
	replies: Vec<uint8>;
	events: VtEvents;
	heldSinceMs: float64 | null;
	holdFailed: boolean;
	freed: boolean;
	holdLimitMs: float64;
	clipboard: string | null;
	readFrame: Vec<uint8> | null;
	readAsked: boolean;
	running: Running | null;
	promptAt: int32 | null;
	anchors: Vec<TrackedAnchor>;
	nextAnchor: int32;
	dark: boolean;
	programs: ProgramReports;
	directoryRevision: uint64;
}

export function fresh(
	this typeof Effects,
	state: GhosttyRenderState,
): Effects {
	return {
		state: state,
		replies: [],
		events: noEvents(),
		heldSinceMs: null,
		holdFailed: false,
		freed: false,
		holdLimitMs: HOLD_LIMIT_MS,
		clipboard: null,
		readFrame: null,
		readAsked: false,
		running: null,
		promptAt: null,
		anchors: [],
		nextAnchor: 0,
		dark: true,
		programs: ProgramReports.create(),
		directoryRevision: 0,
	};
}

export function effectsAt(p: Ptr<void>): Effects {
	return Handle.at<Effects>(p).value();
}
