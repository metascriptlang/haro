import { exists, readDirNames } from "std/fs";
import { basename, dirname, join } from "std/fs/path";
import {
	CloseReason, Connection, Listener, connectToUnix, listenUnix, socketPath,
} from "../server/transport";
import { AppCommand } from "./command";
import {
	MAX_WINDOW_PACKET_BYTES, WindowPacket, WindowReply, WindowReplyKind,
	WindowRequest, WindowRequestKind, WindowStatus, readWindowReply,
	readWindowRequest,
} from "./windowWire";

when (windows) {
	@include("process.h");
	extern function processId(): int32 from "_getpid";
} else {
	@include("unistd.h");
	extern function processId(): int32 from "getpid";
}

const REQUEST_MS: int32 = 5000;
const CONNECT_MS: int32 = 1000;
const DISCOVER_MS: int32 = 100;
const POLL_MS: int32 = 5;
const MAX_CONNECTIONS: int32 = 16;
const WINDOW_PREFIX = "window-";
const WINDOW_SUFFIX = ".sock";

export function windowPid(): int32 { return processId(); }

export function windowSocket(pid: int32): string {
	return join(dirname(socketPath()), `${WINDOW_PREFIX}${pid}${WINDOW_SUFFIX}`);
}

export interface WindowTarget {
	status: () => WindowStatus;
	run: (command: AppCommand) => void;
	shot: (path: string, done: (reply: WindowReply) => void) => void;
}

async function expire(c: Connection): Promise<void> {
	await sleepAsync(REQUEST_MS);
	if (c.isOpen()) { c.close(); }
}

export class WindowControl {
	readonly path: string;
	private target: WindowTarget;
	listener: Listener | null = null;
	private clients: Connection[] = [];
	private open: boolean = true;

	constructor(path: string, target: WindowTarget) {
		this.path = path;
		this.target = target;
	}

	close(): void {
		if (!this.open) { return; }
		this.open = false;
		const listener = this.listener;
		this.listener = null;
		if (listener !== null) { listener.close(); }
		const clients = this.clients;
		this.clients = [];
		for (const c of clients) { c.close(); }
	}

	private reply(c: Connection, reply: WindowReply, after: AppCommand | null): void {
		let text = JSON.stringify(reply) + "\n";
		if (text.byteLength() > MAX_WINDOW_PACKET_BYTES) {
			const failed: WindowReply = {
				kind: WindowReplyKind.Failed,
				message: "window status exceeds 1 MiB",
			};
			text = JSON.stringify(failed) + "\n";
		}
		if (!c.send([...text.asBytes()])) { c.close(); return; }
		c.whenIdle((): void => {
			c.finish();
			if (after !== null) { this.target.run(after); }
		});
	}

	private refuse(c: Connection, message: string): void {
		this.reply(c, { kind: WindowReplyKind.Failed, message }, null);
	}

	private answer(c: Connection, text: string): void {
		const parsed = readWindowRequest(text);
		if (!parsed.ok) { this.refuse(c, parsed.error); return; }
		const request = parsed.value;
		try {
			const status = this.target.status();
			match (request.kind) {
				WindowRequestKind.Status => {
					this.reply(c, { kind: WindowReplyKind.Status, status }, null);
				},
				WindowRequestKind.Shot => {
					this.target.shot(request.path, (reply: WindowReply): void => {
						if (c.isOpen()) { this.reply(c, reply, null); }
					});
				},
				WindowRequestKind.Run => {
					this.reply(c, {
						kind: WindowReplyKind.Accepted, pid: status.pid,
					}, request.command);
				},
			}
		} catch (error) {
			this.refuse(c, `${error}`);
		}
	}

	accept(c: Connection): void {
		if (!this.open || this.clients.length >= MAX_CONNECTIONS) {
			c.close();
			return;
		}
		this.clients.push(c);
		const packet = new WindowPacket();
		let answered = false;
		c.start((chunk: uint8[]): void => {
			if (answered) { c.close(); return; }
			const got = packet.push(chunk);
			if (got.ok && got.value === null) { return; }
			answered = true;
			if (!got.ok) { this.refuse(c, got.error); return; }
			if (got.value !== null) { this.answer(c, got.value); }
		}, (why: CloseReason): void => {
			this.clients = this.clients.filter((known: Connection): boolean => known !== c);
		});
		const _expiring = expire(c);
	}
}

export function listenWindow(
	path: string,
	target: WindowTarget,
): Result<WindowControl, string> {
	const control = new WindowControl(path, target);
	const listening = listenUnix(path, {
		accepted: (c: Connection): void => { control.accept(c); },
		failed: (): void => { control.close(); },
	});
	if (!listening.ok) {
		control.close();
		return Result.err(`cannot listen for window control at ${path}: ` +
			listening.error.toString());
	}
	control.listener = listening.value;
	return Result.ok(control);
}

function wrongReply(
	asked: WindowRequestKind,
	got: WindowReplyKind,
): string | null {
	return match (asked) {
		WindowRequestKind.Status => got == WindowReplyKind.Status ?
			null : "window did not return its status",
		WindowRequestKind.Run => got == WindowReplyKind.Accepted ?
			null : "window did not accept the command",
		WindowRequestKind.Shot => got == WindowReplyKind.Shot ?
			null : "window did not return a shot",
	};
}

export async function askWindow(
	path: string,
	request: WindowRequest,
): Promise<Result<WindowReply, string>> {
	const connected = await connectToUnix(path, CONNECT_MS);
	if (!connected.ok) { return Result.err(`no Haro window answers at ${path}`); }
	const c = connected.value;
	const packet = new WindowPacket();
	let answer: WindowReply | null = null;
	let error = "";
	let closed = false;
	c.start((chunk: uint8[]): void => {
		const got = packet.push(chunk);
		if (!got.ok) { error = got.error; return; }
		const text = got.value;
		if (text === null) { return; }
		const reply = readWindowReply(text);
		if (reply.ok) { answer = reply.value; }
		else { error = reply.error; }
	}, (why: CloseReason): void => { closed = true; });
	const bytes: uint8[] = [...(JSON.stringify(request) + "\n").asBytes()];
	if (bytes.length > MAX_WINDOW_PACKET_BYTES || !c.send(bytes)) {
		c.close();
		return Result.err("cannot send window request within 1 MiB");
	}
	const deadline = Date.now() + REQUEST_MS;
	while (answer === null && error == "" && !closed && Date.now() < deadline) {
		await sleepAsync(POLL_MS);
	}
	c.close();
	if (error != "") { return Result.err(`invalid window reply: ${error}`); }
	const got = answer;
	if (got === null) { return Result.err(`window at ${path} did not answer in time`); }
	if (got.kind == WindowReplyKind.Failed) { return Result.err(got.message); }
	const wrong = wrongReply(request.kind, got.kind);
	if (wrong !== null) { return Result.err(wrong); }
	return Result.ok<WindowReply, string>(got);
}

export async function findWindow(pid: int32 | null): Promise<Result<string, string>> {
	if (pid !== null) {
		if (pid < 1) { return Result.err("window process ID must be positive"); }
		return Result.ok(windowSocket(pid));
	}
	const dir = dirname(socketPath());
	if (!exists(dir)) { return Result.err("no running Haro window"); }
	const listed = readDirNames(dir);
	if (!listed.ok) { return Result.err(`cannot list Haro windows in ${dir}`); }
	const live: string[] = [];
	for (const entry of listed.value) {
		const name = basename(entry);
		if (!name.startsWith(WINDOW_PREFIX) || !name.endsWith(WINDOW_SUFFIX)) {
			continue;
		}
		const digits = name.slice(WINDOW_PREFIX.length, -WINDOW_SUFFIX.length);
		const value = parseFloat(digits);
		if (!(value >= 1 && value <= 2147483647) || value.toString() != digits) {
			continue;
		}
		const path = join(dir, name);
		const got = await connectToUnix(path, DISCOVER_MS);
		if (!got.ok) { continue; }
		got.value.close();
		live.push(path);
	}
	if (live.length == 0) { return Result.err("no running Haro window"); }
	if (live.length != 1) {
		return Result.err("multiple Haro windows answer; choose --window PID");
	}
	return Result.ok(live[0]);
}
