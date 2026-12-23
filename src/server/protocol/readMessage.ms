import {
	Message,
	MessageKind,
	ProtocolError,
	Role,
	ScreenFormat,
} from "./message";
import { layout } from "./readLayout";
import { command, event } from "./readWorkspace";
import {
	Reader,
	blob,
	flag,
	i32,
	i64,
	memberOf,
	pane,
	text,
	texts,
	u32,
	u64,
	u8,
} from "./reader";
import {
	introducedIn,
	sentBuiltAt,
	tellsBuild,
	tellsLogin,
	tellsRelease,
} from "./version";

export const ROLES: Role[] = [Role.Window, Role.Cli];
export const SCREEN_FORMATS: ScreenFormat[] = [
	ScreenFormat.VtBytes,
	ScreenFormat.Native,
];

function screen(this r: Reader): Result<Message, ProtocolError> {
	const id = try r.pane();
	const cols = try r.i32();
	const rows = try r.i32();
	const format = try memberOf(
		SCREEN_FORMATS,
		try r.u8(),
		ProtocolError.UnknownScreenFormat,
	);
	const bytes = try r.blob();
	return Result.ok({
		kind: MessageKind.Screen,
		pane: id,
		cols: cols,
		rows: rows,
		format: format,
		bytes: bytes,
	});
}

export function message(
	this r: Reader,
	kind: MessageKind,
): Result<Message, ProtocolError> {
	if (r.version < introducedIn(kind)) {
		return Result.err(ProtocolError.UnknownMessageType);
	}
	return match (kind) {
		MessageKind.Hello => {
			const version = try r.u32();
			const role = try memberOf(ROLES, try r.u8(), ProtocolError.UnknownRole);
			const cols = try r.i32();
			const rows = try r.i32();
			const vtBuild = try r.text();
			Result.ok({
				kind: MessageKind.Hello,
				version: version,
				role: role,
				cols: cols,
				rows: rows,
				vtBuild: vtBuild,
			})
		},
		MessageKind.Welcome => {
			const version = try r.u32();
			const pid = try r.i32();
			const vtBuild = try r.text();
			const build = tellsBuild(version) ? try r.text() : "";
			if (sentBuiltAt(version)) { const _builtAt = try r.i64(); }
			const release = tellsRelease(version) ? try r.text() : "";
			const login = tellsLogin(version) ? try r.u32() : 0;
			Result.ok({
				kind: MessageKind.Welcome,
				version: version,
				serverPid: pid,
				vtBuild: vtBuild,
				build: build,
				release: release,
				login: login,
			})
		},
		MessageKind.Attach => Result.ok({ kind: MessageKind.Attach }),
		MessageKind.Layout => r.layout(),
		MessageKind.Screen => r.screen(),
		MessageKind.Command => {
			const c = try r.command();
			Result.ok({ kind: MessageKind.Command, command: c })
		},
		MessageKind.Event => {
			const e = try r.event();
			Result.ok({ kind: MessageKind.Event, event: e })
		},
		MessageKind.Input => {
			const id = try r.pane();
			const bytes = try r.blob();
			Result.ok({ kind: MessageKind.Input, pane: id, bytes: bytes })
		},
		MessageKind.Output => {
			const id = try r.pane();
			const seq = try r.u64();
			const bytes = try r.blob();
			Result.ok({
				kind: MessageKind.Output,
				pane: id,
				seq: seq,
				bytes: bytes,
			})
		},
		MessageKind.Fit => {
			const cols = try r.i32();
			const rows = try r.i32();
			Result.ok({ kind: MessageKind.Fit, cols: cols, rows: rows })
		},
		MessageKind.Exited => {
			const id = try r.pane();
			const exitCode = try r.i32();
			Result.ok({ kind: MessageKind.Exited, pane: id, code: exitCode })
		},
		MessageKind.Failed => {
			const id = try r.pane();
			const reason = try r.text();
			Result.ok({ kind: MessageKind.Failed, pane: id, reason: reason })
		},
		MessageKind.AskBusy => {
			const id = try r.pane();
			Result.ok({ kind: MessageKind.AskBusy, pane: id })
		},
		MessageKind.Busy => {
			const id = try r.pane();
			const busy = try r.flag();
			Result.ok({ kind: MessageKind.Busy, pane: id, busy: busy })
		},
		MessageKind.Refused => {
			const reason = try r.text();
			Result.ok({ kind: MessageKind.Refused, reason: reason })
		},
		MessageKind.Bye => Result.ok({ kind: MessageKind.Bye }),
		MessageKind.Stop => Result.ok({ kind: MessageKind.Stop }),
		MessageKind.AskStatus => Result.ok({ kind: MessageKind.AskStatus }),
		MessageKind.Status => {
			const listeners = try r.texts();
			const clients = try r.texts();
			Result.ok({
				kind: MessageKind.Status,
				listeners: listeners,
				clients: clients,
			})
		},
		MessageKind.Ping => {
			const nonce = try r.u64();
			const rttMicros = try r.u32();
			Result.ok({ kind: MessageKind.Ping, nonce: nonce, rttMicros: rttMicros })
		},
		MessageKind.Pong => {
			const nonce = try r.u64();
			Result.ok({ kind: MessageKind.Pong, nonce: nonce })
		},
		MessageKind.Proxied => Result.ok({ kind: MessageKind.Proxied }),
		MessageKind.Unseen => {
			const id = try r.pane();
			const unseen = try r.flag();
			Result.ok({ kind: MessageKind.Unseen, pane: id, unseen: unseen })
		},
		MessageKind.Looked => {
			const id = try r.pane();
			const turns = try r.u64();
			Result.ok({ kind: MessageKind.Looked, pane: id, turns: turns })
		},
		MessageKind.Agent => {
			const id = try r.pane();
			const agent = try r.text();
			const session = try r.text();
			const args = try r.text();
			Result.ok({
				kind: MessageKind.Agent,
				pane: id,
				agent: agent,
				session: session,
				args: args,
			})
		},
		MessageKind.Sync => {
			const id = try r.pane();
			Result.ok({ kind: MessageKind.Sync, pane: id })
		},
		MessageKind.Restart => Result.ok({ kind: MessageKind.Restart }),
		MessageKind.Pause => Result.ok({ kind: MessageKind.Pause }),
		MessageKind.Paused => Result.ok({ kind: MessageKind.Paused }),
		MessageKind.Resume => {
			const id = try r.pane();
			const command = try r.texts();
			Result.ok({ kind: MessageKind.Resume, pane: id, command: command })
		},
		MessageKind.AskForeground => {
			const id = try r.pane();
			Result.ok({ kind: MessageKind.AskForeground, pane: id })
		},
		MessageKind.Foreground => {
			const id = try r.pane();
			const words = try r.texts();
			Result.ok({ kind: MessageKind.Foreground, pane: id, words: words })
		},
	};
}
