import { isAbsolute } from "std/fs/path";
import { AppCommand, AppCommandKind, paneCommandOf } from "./command";
import { HostId, HostPane, HostSession, HostTab } from "../workspace/hosted";
import { PaneId } from "../workspace/tree";
import { SidebarHost, ViewTheme } from "../surface/sidebar";
import { FrameView } from "../surface/frame";
import { HostDialogView } from "../surface/dialog";

export const MAX_WINDOW_PACKET_BYTES: int32 = 1024 * 1024;
const MAX_JSON_DEPTH: int32 = 64;
const MAX_INT32_CHARS: int32 = 11;

export struct WindowStatus {
	pid: int32;
	hosts: SidebarHost[];
	sidebarCols: int32;
	frame: FrameView;
	theme: ViewTheme;
	closePrompt: boolean;
	hostDialog: HostDialogView;
}

export enum WindowRequestKind {
	Run,
	Status,
	Shot,
}

export struct WindowRequest = match (kind: WindowRequestKind) {
	WindowRequestKind.Run => { command: AppCommand },
	WindowRequestKind.Status => {},
	WindowRequestKind.Shot => { path: string },
};

export enum WindowReplyKind {
	Accepted,
	Status,
	Failed,
	Shot,
}

export struct WindowReply = match (kind: WindowReplyKind) {
	WindowReplyKind.Accepted => { pid: int32 },
	WindowReplyKind.Status => { status: WindowStatus },
	WindowReplyKind.Failed => { message: string },
	WindowReplyKind.Shot => { path: string, width: int32, height: int32 },
};

export class WindowPacket {
	private bytes: uint8[] = [];
	private complete: boolean = false;

	push(chunk: Readonly<Span<uint8>>): Result<string | null, string> {
		if (this.complete) { return Result.err("one request per connection"); }
		if (chunk.length > MAX_WINDOW_PACKET_BYTES - this.bytes.length) {
			return Result.err("window packet exceeds 1 MiB");
		}
		for (let i: int32 = 0; i < chunk.length; i++) {
			if (chunk[i] != 10) { this.bytes.push(chunk[i]); continue; }
			this.complete = true;
			if (i + 1 != chunk.length) {
				return Result.err("one request per connection");
			}
			const text = this.bytes.asString();
			const encoded = text.asBytes();
			if (encoded.length != this.bytes.length) {
				return Result.err("window packet contains invalid text encoding");
			}
			for (let at: int32 = 0; at < encoded.length; at++) {
				if (encoded[at] != this.bytes[at]) {
					return Result.err("window packet contains invalid text encoding");
				}
			}
			return Result.ok(text);
		}
		return Result.ok(null);
	}
}

function checkInt32(token: string): Result<void, string> {
	const first: int32 = token.startsWith("-") ? 1 : 0;
	if (token.length == first || token.length > MAX_INT32_CHARS ||
		(token.charAt(first) == "0" && token.length > first + 1)) {
		return Result.err("window request numbers must be int32 integers");
	}
	for (let i = first; i < token.length; i++) {
		const digit = token.charCodeAt(i) - "0".code;
		if (digit < 0 || digit > 9) {
			return Result.err("window request numbers must be int32 integers");
		}
	}
	const value = parseFloat(token);
	if (value < -2147483648 || value > 2147483647) {
		return Result.err("window request integer is outside int32");
	}
	return Result.ok(null);
}

function startsNumber(ch: string): boolean {
	return ch == "-" || (ch >= "0" && ch <= "9");
}

function numberEnd(text: string, start: int32): int32 {
	let end = start;
	while (end < text.length && !",}] \t\r\n".includes(text.charAt(end))) {
		end++;
	}
	return end;
}

function jsonLimits(text: string, integers: boolean): Result<void, string> {
	if (text.byteLength() > MAX_WINDOW_PACKET_BYTES) {
		return Result.err("window packet exceeds 1 MiB");
	}
	let quoted = false;
	let escaped = false;
	let depth: int32 = 0;
	for (let i: int32 = 0; i < text.length; i++) {
		const ch = text.charAt(i);
		if (quoted) {
			if (escaped) { escaped = false; }
			else if (ch == "\\") { escaped = true; }
			else if (ch == "\"") { quoted = false; }
			continue;
		}
		if (ch == "\"") { quoted = true; continue; }
		if (ch == "{" || ch == "[") {
			depth++;
			if (depth > MAX_JSON_DEPTH) {
				return Result.err("window request exceeds 64 nested values");
			}
		}
		if (ch == "}" || ch == "]") { depth--; }
		if (integers && startsNumber(ch)) {
			const end = numberEnd(text, i);
			try checkInt32(text.slice(i, end));
			i = end - 1;
		}
	}
	return Result.ok(null);
}

function checkPane(at: HostPane | null): Result<void, string> {
	if (at !== null && ((at.host as int32) < 0 || (at.pane as int32) < 1)) {
		return Result.err("invalid host or pane identifier");
	}
	return Result.ok(null);
}

function checkTab(at: HostTab): Result<void, string> {
	if ((at.host as int32) < 0 || (at.tab as int32) < 1) {
		return Result.err("invalid host or tab identifier");
	}
	return Result.ok(null);
}

function checkSession(at: HostSession): Result<void, string> {
	if ((at.host as int32) < 0 || (at.session as int32) < 1) {
		return Result.err("invalid host or session identifier");
	}
	return Result.ok(null);
}

function checkHost(host: HostId | null): Result<void, string> {
	if (host !== null && (host as int32) < 0) {
		return Result.err("invalid host identifier");
	}
	return Result.ok(null);
}

function checkSessionName(name: string | null): Result<void, string> {
	if (name !== null && name.trim() == "") {
		return Result.err("empty session name");
	}
	return Result.ok(null);
}

function checkSwap(at: HostPane, target: PaneId): Result<void, string> {
	try checkPane(at);
	try checkPane({ host: at.host, pane: target });
	if (at.pane == target) {
		return Result.err("cannot swap a pane with itself");
	}
	return Result.ok(null);
}

function checkCommand(c: AppCommand): Result<void, string> {
	match (c.kind) {
		AppCommandKind.ClosePane | AppCommandKind.SplitPane |
		AppCommandKind.ZoomPane => { return checkPane(c.pane); },
		AppCommandKind.FocusPane | AppCommandKind.DismissNotice |
		AppCommandKind.SelectAtCursor | AppCommandKind.AdjustSelection |
		AppCommandKind.ClearSelection => { return checkPane(c.pane); },
		AppCommandKind.MoveDivider => {
			return checkPane({ host: c.host, pane: c.pane });
		},
		AppCommandKind.SelectTab | AppCommandKind.CloseTabAt |
		AppCommandKind.BeginTabRename | AppCommandKind.SetTabTitle => {
			return checkTab(c.tab);
		},
		AppCommandKind.NewTab => { return checkHost(c.host); },
		AppCommandKind.NewSession => {
			try checkHost(c.host);
			return checkSessionName(c.name);
		},
		AppCommandKind.SelectSession => { return checkSession(c.session); },
		AppCommandKind.RenameSession => {
			try checkSession(c.session);
			return checkSessionName(c.name);
		},
		AppCommandKind.ChooseHost => { return checkHost(c.host); },
		AppCommandKind.GotoTab => {
			if (c.index < 0) { return Result.err("invalid tab index"); }
		},
		AppCommandKind.PaneAction => {
			try checkPane(c.pane);
			if (paneCommandOf(c.action) === null) {
				return Result.err(`${c.action.toString()} is not a pane action`);
			}
		},
		AppCommandKind.SwapPanes => { return checkSwap(c.pane, c.target); },
		AppCommandKind.SendText => {
			try checkPane(c.pane);
			if (c.text == "") { return Result.err("empty text"); }
		},
		AppCommandKind.SelectAt => {
			try checkPane(c.pane);
			if (c.row < 0 || c.col < 0) {
				return Result.err("invalid row or column");
			}
		},
		AppCommandKind.ViewCommand => {
			if (c.view == "") { return Result.err("empty view name"); }
			if (c.command == "") { return Result.err("empty view command"); }
		},
		_ => {},
	}
	return Result.ok(null);
}

export function readWindowRequest(text: string): Result<WindowRequest, string> {
	try jsonLimits(text, true);
	const request = try JSON.parse<WindowRequest>(text);
	match (request.kind) {
		WindowRequestKind.Run => { try checkCommand(request.command); },
		WindowRequestKind.Status => {},
		WindowRequestKind.Shot => {
			if (!isAbsolute(request.path)) {
				return Result.err(
					`a shot needs an absolute path, not '${request.path}'`,
				);
			}
		},
	}
	return Result.ok(request);
}

function checkPid(pid: int32): Result<void, string> {
	if (pid < 1) { return Result.err("invalid window process ID"); }
	return Result.ok(null);
}

export function readWindowReply(text: string): Result<WindowReply, string> {
	try jsonLimits(text, false);
	const reply = try JSON.parse<WindowReply>(text);
	match (reply.kind) {
		WindowReplyKind.Accepted => { try checkPid(reply.pid); },
		WindowReplyKind.Status => { try checkPid(reply.status.pid); },
		WindowReplyKind.Shot => {
			if (reply.width < 1 || reply.height < 1) {
				return Result.err("invalid shot size");
			}
		},
		WindowReplyKind.Failed => {
			if (reply.message == "") {
				return Result.err("empty failure from window");
			}
		},
	}
	return Result.ok(reply);
}
