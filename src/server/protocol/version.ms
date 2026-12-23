import { HARO_BUILD, HARO_RELEASE } from "../buildVersion";
import { Message, MessageKind } from "./message";

export const PROTOCOL_VERSION: uint32 = 17;
export const OLDEST_PROTOCOL: uint32 = 4;
const EVERY_PROTOCOL: uint32 = 0;
const SPLIT_SIDE_PROTOCOL: uint32 = 5;
const SEEN_TURNS_PROTOCOL: uint32 = 6;
const FOCUS_FROM_PROTOCOL: uint32 = 7;
export const SWAP_PANES_PROTOCOL: uint32 = 8;
const AGENTS_PROTOCOL: uint32 = 9;
const UPSTREAM_PROTOCOL: uint32 = 10;
const BUILD_PROTOCOL: uint32 = 11;
const BUILT_AT_PROTOCOL: uint32 = 12;
const HANDOVER_PROTOCOL: uint32 = 13;
const PAUSE_PROTOCOL: uint32 = 14;
const RELEASE_PROTOCOL: uint32 = 15;
const RESUME_PROTOCOL: uint32 = 16;
const LOGIN_PROTOCOL: uint32 = 17;

export function introducedIn(kind: MessageKind): uint32 {
	return match (kind) {
		MessageKind.Looked => SEEN_TURNS_PROTOCOL,
		MessageKind.Agent => AGENTS_PROTOCOL,
		MessageKind.Sync => UPSTREAM_PROTOCOL,
		MessageKind.Restart => HANDOVER_PROTOCOL,
		MessageKind.Pause | MessageKind.Paused => PAUSE_PROTOCOL,
		MessageKind.Resume | MessageKind.AskForeground | MessageKind.Foreground =>
			RESUME_PROTOCOL,
		_ => EVERY_PROTOCOL,
	};
}

export function spoken(version: uint32): boolean {
	return version >= OLDEST_PROTOCOL && version <= PROTOCOL_VERSION;
}

export function splitsBefore(version: uint32): boolean {
	return version >= SPLIT_SIDE_PROTOCOL;
}

export function countsSeenTurns(version: uint32): boolean {
	return version >= SEEN_TURNS_PROTOCOL;
}

export function focusesFrom(version: uint32): boolean {
	return version >= FOCUS_FROM_PROTOCOL;
}

export function swapsPanes(version: uint32): boolean {
	return version >= SWAP_PANES_PROTOCOL;
}

export function recordsAgents(version: uint32): boolean {
	return version >= AGENTS_PROTOCOL;
}

export function tracksUpstream(version: uint32): boolean {
	return version >= UPSTREAM_PROTOCOL;
}

// A server names its build in Welcome, so a window of another build replaces it.
export function tellsBuild(version: uint32): boolean {
	return version >= BUILD_PROTOCOL;
}

// Protocol 12 to 14 sent a build time no build ever set; 15 sends the declared
// release in its place, so a window replaces only a server of an older release.
export function sentBuiltAt(version: uint32): boolean {
	return version >= BUILT_AT_PROTOCOL && version < RELEASE_PROTOCOL;
}

export function tellsRelease(version: uint32): boolean {
	return version >= RELEASE_PROTOCOL;
}

// The macOS login a server was started in, 0 when it has none.
export function tellsLogin(version: uint32): boolean {
	return version >= LOGIN_PROTOCOL;
}

// A planned restart: the server hands its programs over to the next one instead
// of ending them.
export function handsOver(version: uint32): boolean {
	return version >= HANDOVER_PROTOCOL;
}

// Before a planned restart the server pauses a window's typing: the window
// answers behind every keystroke it already sent and holds what it types next
// until it is attached to the next server.
export function pausesInput(version: uint32): boolean {
	return version >= PAUSE_PROTOCOL;
}

const VERSION_REFUSAL_HEAD = "protocol version ";
const VERSION_REFUSAL_MARK = " refused: ";

export function versionRefusal(asked: uint32, because: string): string {
	return `${VERSION_REFUSAL_HEAD}${asked}${VERSION_REFUSAL_MARK}${because}`;
}

export function refusesVersion(reason: string): boolean {
	return reason.startsWith(VERSION_REFUSAL_HEAD) &&
		reason.includes(VERSION_REFUSAL_MARK);
}

export function greet(
	version: uint32,
	serverPid: int32,
	vtBuild: string,
	build: string = HARO_BUILD,
	release: string = HARO_RELEASE,
	login: uint32 = 0,
): Message {
	if (!spoken(version)) {
		return {
			kind: MessageKind.Refused,
			reason: versionRefusal(
				version,
				`this server speaks ${OLDEST_PROTOCOL} to ${PROTOCOL_VERSION}`,
			),
		};
	}
	return {
		kind: MessageKind.Welcome,
		version: version,
		serverPid: serverPid,
		vtBuild: vtBuild,
		build: build,
		release: release,
		login: login,
	};
}
