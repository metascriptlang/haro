import { PaneContext } from "../../workspace/paneContext";
import { PaneId, TabId } from "../../workspace/tree";
import {
	Session,
	Tab,
	WorkspaceCommand,
	WorkspaceEvent,
} from "../../workspace/workspace";

export const HEADER_BYTES: int32 = 5;
export const MAX_PAYLOAD_BYTES: int32 = 64 * 1024 * 1024;
const SCREEN_FIELDS_BYTES: int32 = 17;
export const MAX_SCREEN_BYTES: int32 = MAX_PAYLOAD_BYTES - SCREEN_FIELDS_BYTES;
export const MAX_TREE_DEPTH: int32 = 128;

export enum Role {
	Window,
	Cli,
}

export enum ScreenFormat {
	VtBytes,
	Native,
}

export enum MessageKind {
	Hello,
	Welcome,
	Attach,
	Layout,
	Screen,
	Command,
	Event,
	Input,
	Output,
	Fit,
	Exited,
	Failed,
	AskBusy,
	Busy,
	Refused,
	Bye,
	Stop,
	AskStatus,
	Status,
	Ping,
	Pong,
	Proxied,
	Unseen,
	Looked,
	Agent,
	Sync,
	Restart,
	Pause,
	Paused,
	Resume,
	AskForeground,
	Foreground,
}

export struct Message = match (kind: MessageKind) {
	MessageKind.Hello => {
		version: uint32,
		role: Role,
		cols: int32,
		rows: int32,
		vtBuild: string,
	},
	MessageKind.Welcome => {
		version: uint32,
		serverPid: int32,
		vtBuild: string,
		build: string,
		release: string,
		login: uint32,
	},
	MessageKind.Attach => {},
	MessageKind.Layout => {
		sessions: Session[],
		tabs: Tab[],
		active: TabId | null,
		contexts: PaneContext[],
	},
	MessageKind.Screen => {
		pane: PaneId,
		cols: int32,
		rows: int32,
		format: ScreenFormat,
		bytes: uint8[],
	},
	MessageKind.Command => { command: WorkspaceCommand },
	MessageKind.Event => { event: WorkspaceEvent },
	MessageKind.Input => { pane: PaneId, bytes: uint8[] },
	MessageKind.Output => { pane: PaneId, seq: uint64, bytes: uint8[] },
	MessageKind.Fit => { cols: int32, rows: int32 },
	MessageKind.Exited => { pane: PaneId, code: int32 },
	MessageKind.Failed => { pane: PaneId, reason: string },
	MessageKind.AskBusy => { pane: PaneId },
	MessageKind.Busy => { pane: PaneId, busy: boolean },
	MessageKind.Refused => { reason: string },
	MessageKind.Bye => {},
	MessageKind.Stop => {},
	MessageKind.AskStatus => {},
	MessageKind.Status => { listeners: string[], clients: string[] },
	MessageKind.Ping => { nonce: uint64, rttMicros: uint32 },
	MessageKind.Pong => { nonce: uint64 },
	MessageKind.Proxied => {},
	MessageKind.Unseen => { pane: PaneId, unseen: boolean },
	MessageKind.Looked => { pane: PaneId, turns: uint64 },
	MessageKind.Agent => {
		pane: PaneId,
		agent: string,
		session: string,
		args: string,
	},
	MessageKind.Sync => { pane: PaneId },
	MessageKind.Restart => {},
	MessageKind.Pause => {},
	MessageKind.Paused => {},
	MessageKind.Resume => { pane: PaneId, command: string[] },
	MessageKind.AskForeground => { pane: PaneId },
	MessageKind.Foreground => { pane: PaneId, words: string[] },
};

export enum ProtocolError {
	PayloadTooLarge,
	UnknownMessageType,
	PayloadTruncated,
	TrailingBytes,
	UnknownRole,
	UnknownScreenFormat,
	UnknownCommand,
	UnknownEvent,
	UnknownAxis,
	UnknownDirection,
	UnknownNodeKind,
	BadPresenceTag,
	MalformedText,
	RatioOutOfRange,
	TreeTooDeep,
	BadPacking,
	InvalidSession,
	InvalidContext,
	NewerThanPeer,
}

export function screenFormat(
	clientVtBuild: string,
	serverVtBuild: string,
): ScreenFormat {
	if (clientVtBuild.length > 0 && clientVtBuild == serverVtBuild) {
		return ScreenFormat.Native;
	}
	return ScreenFormat.VtBytes;
}
