import { isAbsolute } from "std/fs/path";
import { AppCommand, AppCommandKind, paneCommandOf } from "./command";
import { SidebarHost, ViewTheme } from "../surface/sidebar";
import { FrameView } from "../surface/frame";
import { HostDialogView } from "../surface/dialog";

export const MAX_WINDOW_PACKET_BYTES: int32 = 1024 * 1024;
const MAX_JSON_DEPTH: int32 = 64;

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
		if (!integers || (ch != "-" && (ch < "0" || ch > "9"))) { continue; }
		const start = i;
		while (i < text.length && !",}] \t\r\n".includes(text.charAt(i))) {
			i++;
		}
		const token = text.slice(start, i);
		const first: int32 = token.startsWith("-") ? 1 : 0;
		if (token.length == first || token.length > 11 ||
			(token.charAt(first) == "0" && token.length > first + 1)) {
			return Result.err("window request numbers must be int32 integers");
		}
		for (let digit = first; digit < token.length; digit++) {
			const code = token.charCodeAt(digit) - "0".code;
			if (code < 0 || code > 9) {
				return Result.err("window request numbers must be int32 integers");
			}
		}
		const value = parseFloat(token);
		if (value < -2147483648 || value > 2147483647) {
			return Result.err("window request integer is outside int32");
		}
		i--;
	}
	return Result.ok(null);
}

export function readWindowRequest(text: string): Result<WindowRequest, string> {
	try jsonLimits(text, true);
	const request = try JSON.parse<WindowRequest>(text);
	if (request.kind == WindowRequestKind.Shot && !isAbsolute(request.path)) {
		return Result.err(`a shot needs an absolute path, not '${request.path}'`);
	}
	if (request.kind != WindowRequestKind.Run) { return Result.ok<WindowRequest, string>(request); }
	const c = request.command;
	match (c.kind) {
		AppCommandKind.ClosePane | AppCommandKind.SplitPane | AppCommandKind.ZoomPane => {
			if (c.pane !== null && ((c.pane.host as int32) < 0 ||
				(c.pane.pane as int32) < 1)) {
				return Result.err("invalid host or pane identifier");
			}
		},
		AppCommandKind.FocusPane | AppCommandKind.DismissNotice => {
			if ((c.pane.host as int32) < 0 || (c.pane.pane as int32) < 1) {
				return Result.err("invalid host or pane identifier");
			}
		},
		AppCommandKind.MoveDivider => {
			if ((c.host as int32) < 0 || (c.pane as int32) < 1) {
				return Result.err("invalid host or pane identifier");
			}
		},
		AppCommandKind.SelectTab | AppCommandKind.CloseTabAt |
		AppCommandKind.BeginTabRename | AppCommandKind.SetTabTitle => {
			if ((c.tab.host as int32) < 0 || (c.tab.tab as int32) < 1) {
				return Result.err("invalid host or tab identifier");
			}
		},
		AppCommandKind.NewTab | AppCommandKind.NewSession => {
			if (c.host !== null && (c.host as int32) < 0) {
				return Result.err("invalid host identifier");
			}
			if (c.kind == AppCommandKind.NewSession &&
				c.name !== null && c.name.trim() == "") {
				return Result.err("empty session name");
			}
		},
		AppCommandKind.SelectSession | AppCommandKind.RenameSession => {
			if ((c.session.host as int32) < 0 ||
				(c.session.session as int32) < 1) {
				return Result.err("invalid host or session identifier");
			}
			if (c.kind == AppCommandKind.RenameSession && c.name.trim() == "") {
				return Result.err("empty session name");
			}
		},
		AppCommandKind.ChooseHost => {
			if ((c.host as int32) < 0) {
				return Result.err("invalid host identifier");
			}
		},
		AppCommandKind.GotoTab => {
			if (c.index < 0) { return Result.err("invalid tab index"); }
		},
		AppCommandKind.PaneAction => {
			if (c.pane !== null && ((c.pane.host as int32) < 0 ||
				(c.pane.pane as int32) < 1)) {
				return Result.err("invalid host or pane identifier");
			}
			if (paneCommandOf(c.action) === null) {
				return Result.err(`${c.action.toString()} is not a pane action`);
			}
		},
		AppCommandKind.SwapPanes => {
			if ((c.pane.host as int32) < 0 || (c.pane.pane as int32) < 1 ||
				(c.target as int32) < 1) {
				return Result.err("invalid host or pane identifier");
			}
			if ((c.pane.pane as int32) == (c.target as int32)) {
				return Result.err("cannot swap a pane with itself");
			}
		},
		AppCommandKind.SendText => {
			if ((c.pane.host as int32) < 0 || (c.pane.pane as int32) < 1) {
				return Result.err("invalid host or pane identifier");
			}
			if (c.text == "") { return Result.err("empty text"); }
		},
		AppCommandKind.SelectAt => {
			if ((c.pane.host as int32) < 0 || (c.pane.pane as int32) < 1) {
				return Result.err("invalid host or pane identifier");
			}
			if (c.row < 0 || c.col < 0) { return Result.err("invalid row or column"); }
		},
		AppCommandKind.SelectAtCursor | AppCommandKind.AdjustSelection |
		AppCommandKind.ClearSelection => {
			if ((c.pane.host as int32) < 0 || (c.pane.pane as int32) < 1) {
				return Result.err("invalid host or pane identifier");
			}
		},
		AppCommandKind.ViewCommand => {
			if (c.view == "") { return Result.err("empty view name"); }
			if (c.command == "") { return Result.err("empty view command"); }
		},
		_ => {},
	}
	return Result.ok(request);
}

export function readWindowReply(text: string): Result<WindowReply, string> {
	try jsonLimits(text, false);
	const reply = try JSON.parse<WindowReply>(text);
	if (reply.kind == WindowReplyKind.Accepted) {
		if (reply.pid < 1) { return Result.err("invalid window process ID"); }
	} else if (reply.kind == WindowReplyKind.Status) {
		if (reply.status.pid < 1) { return Result.err("invalid window process ID"); }
	} else if (reply.kind == WindowReplyKind.Shot) {
		if (reply.width < 1 || reply.height < 1) { return Result.err("invalid shot size"); }
	} else if (reply.message == "") {
		return Result.err("empty failure from window");
	}
	return Result.ok(reply);
}
