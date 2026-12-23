import {
	Decoder,
	Message,
	MessageKind,
	OLDEST_PROTOCOL,
	PROTOCOL_VERSION,
	Role,
	create as decoder,
	encode,
	handsOver,
	push,
	refusesVersion,
} from "./protocol";
import { CloseReason, Connection, PeerProgram, connectToUnix, peerProgram } from "./transport";
import { HARO_BUILD, HARO_RELEASE, newerRelease } from "./buildVersion";
import { CommandKind, Direction } from "../workspace/workspace";
import { PaneId } from "../workspace/tree";

const CONNECT_MS: int32 = 1000;
const ANSWER_MS: int32 = 5000;
const STOP_MS: int32 = 15000;
export const SERVER_START_MS: int32 = 120000;
const POLL_MS: int32 = 5;

export struct StatusReport {
	pid: int32;
	listeners: string[];
	clients: string[];
}

class Asker {
	readonly conn: Connection;
	readonly peer: PeerProgram | null;
	decoder: Decoder = Decoder.create();
	got: Message[] = [];
	closed: boolean = false;
	broken: string = "";
	version: uint32 = PROTOCOL_VERSION;

	constructor(conn: Connection) {
		this.conn = conn;
		this.peer = peerProgram(conn.fd);
	}
}

function say(this a: Asker, m: Message): void {
	const bytes = encode(m, a.version);
	if (bytes.ok) { const _sent = a.conn.send(bytes.value); }
}

function found(this a: Asker, kind: MessageKind): Message | null {
	for (const m of a.got) {
		if (m.kind == kind) { return m; }
	}
	return null;
}

async function waitFor(this a: Asker, done: () => boolean, timeoutMs: int32): Promise<boolean> {
	const deadline = Date.now() + timeoutMs;
	while (!done()) {
		if (Date.now() > deadline) { return false; }
		await sleepAsync(POLL_MS);
	}
	return true;
}

export function nobody(socket: string): string {
	return `no Haro server answers at ${socket}`;
}

async function dialed(socket: string): Promise<Asker | null> {
	let version = PROTOCOL_VERSION;
	while (true) {
		const a = await dialedSpeaking(socket, version);
		const first: Message | null = a !== null && a.got.length > 0 ? a.got[0] : null;
		if (a === null || first === null || first.kind != MessageKind.Refused ||
			!refusesVersion(first.reason) || version == OLDEST_PROTOCOL) { return a; }
		a.conn.close();
		version -= 1;
	}
}

async function dialedSpeaking(socket: string, version: uint32): Promise<Asker | null> {
	const got = await connectToUnix(socket, CONNECT_MS);
	if (!got.ok) { return null; }
	const a = new Asker(got.value);
	a.version = version;
	a.conn.start((chunk: uint8[]): void => {
		const got = a.decoder.push(chunk);
		if (!got.ok) {
			a.broken = got.error.toString();
			return;
		}
		for (const m of got.value) { a.got.push(m); }
	}, (why: CloseReason): void => { a.closed = true; });
	a.say({ kind: MessageKind.Hello, version: version, role: Role.Cli, cols: 0, rows: 0, vtBuild: "" });
	const _answered = await a.waitFor((): boolean => a.got.length > 0 || a.closed || a.broken != "", ANSWER_MS);
	return a;
}

async function greeted(socket: string): Promise<Result<Asker, string>> {
	const a = await dialed(socket);
	if (a === null) { return Result.err(nobody(socket)); }
	if (a.broken != "") { return Result.err(`the server at ${socket} sent a malformed stream: ${a.broken}`); }
	if (a.got.length == 0) {
		a.conn.close();
		return Result.err(`the server at ${socket} did not answer Hello`);
	}
	const first = a.got[0];
	if (first.kind == MessageKind.Refused) { return Result.err(`the server at ${socket} refused: ${first.reason}`); }
	if (first.kind != MessageKind.Welcome) {
		a.conn.close();
		return Result.err(`the server at ${socket} answered Hello with ${first.kind.toString()}`);
	}
	return Result.ok(a);
}

function pidOf(a: Asker): int32 {
	const welcome = a.got[0];
	return welcome.kind == MessageKind.Welcome ? welcome.serverPid : 0;
}

function part(this a: Asker): void {
	a.say({ kind: MessageKind.Bye });
	a.conn.finish();
}

export async function answeringPid(socket: string): Promise<int32 | null> {
	const a = await greeted(socket);
	if (!a.ok) { return null; }
	a.value.part();
	return pidOf(a.value);
}

export struct ServerBuild {
	build: string;
	release: string;
	version: uint32;
	login: uint32;
}

// The build of the server answering at `socket`: build "" for one older than protocol 11 and release ""
// for one older than 15, which do not say; null when nobody answers.
export async function answeringBuild(socket: string): Promise<ServerBuild | null> {
	const a = await greeted(socket);
	if (!a.ok) { return null; }
	a.value.part();
	const welcome = a.value.got[0];
	return welcome.kind == MessageKind.Welcome
		? {
			build: welcome.build,
			release: welcome.release,
			version: welcome.version,
			login: welcome.login,
		} : null;
}

export async function askStatus(socket: string): Promise<Result<StatusReport, string>> {
	const a = try await greeted(socket);
	a.say({ kind: MessageKind.AskStatus });
	const answered = await a.waitFor((): boolean => a.found(MessageKind.Status) !== null || a.closed, ANSWER_MS);
	const status = a.found(MessageKind.Status);
	a.conn.close();
	if (!answered || status === null || status.kind != MessageKind.Status) {
		return Result.err(`the server at ${socket} did not answer the status request`);
	}
	return Result.ok({ pid: pidOf(a), listeners: [...status.listeners], clients: [...status.clients] });
}

async function gone(
	a: Asker,
	socket: string,
	asked: string,
): Promise<Result<int32, string>> {
	const pid = pidOf(a);
	if (await a.waitFor((): boolean => a.closed, STOP_MS)) {
		return Result.ok(pid);
	}
	a.conn.close();
	return Result.err(
		`the server ${pid} at ${socket} was asked to ${asked} and still runs after ${STOP_MS / 1000} s`,
	);
}

export async function askStop(socket: string): Promise<Result<int32, string>> {
	const a = try await greeted(socket);
	a.say({ kind: MessageKind.Stop });
	return await gone(a, socket, "stop");
}

// A planned restart: the server hands every program over to the next one and exits; this returns once
// it has gone, so the next server finds its holders free to take over.
export async function askRestart(
	socket: string,
): Promise<Result<int32, string>> {
	const a = try await greeted(socket);
	if (!handsOver(a.version)) {
		a.conn.close();
		return Result.err(`the server ${pidOf(a)} at ${socket} speaks protocol ${a.version}, too old to hand its programs over`);
	}
	a.say({ kind: MessageKind.Restart });
	return await gone(a, socket, "restart");
}

// Only a server of an older release is replaced, so two windows of different builds never take turns
// replacing it: the older window attaches to the newer server.
export function replaces(running: ServerBuild, build: string, release: string): boolean {
	return running.build != build && newerRelease(release, running.release);
}

// A machine reached over ssh may still run the server from before its last
// install: that one hands its programs over and exits, and the caller starts
// the installed one. One too old to hand over keeps its shells and stays.
export async function retireOlder(
	socket: string,
	build: string = HARO_BUILD,
	release: string = HARO_RELEASE,
): Promise<Result<boolean, string>> {
	const running = await answeringBuild(socket);
	if (
		running === null || !handsOver(running.version) ||
		!replaces(running, build, release)
	) {
		return Result.ok(false);
	}
	const _pid = try await askRestart(socket);
	return Result.ok(true);
}

export async function askFocus(socket: string, from: PaneId, direction: Direction): Promise<Result<void, string>> {
	const a = try await greeted(socket);
	const bytes = encode({
		kind: MessageKind.Command,
		command: { kind: CommandKind.FocusDirection, direction: direction, from: from },
	}, a.version);
	if (!bytes.ok) {
		a.conn.close();
		return Result.err(`the server at ${socket} speaks protocol ${a.version}, too old to move the focus from a pane; stop it and let Haro start this version`);
	}
	let written = false;
	if (a.conn.send(bytes.value)) {
		a.conn.whenIdle((): void => { written = true; });
		const _ended = await a.waitFor((): boolean => written || a.closed, ANSWER_MS);
	}
	a.conn.close();
	return written ? Result.ok(null) :
		Result.err(`could not send the focus request to ${socket}`);
}

export async function askForeground(
	socket: string,
	pane: PaneId,
): Promise<Result<string[], string>> {
	const a = try await greeted(socket);
	const bytes = encode({ kind: MessageKind.AskForeground, pane: pane }, a.version);
	const asked = bytes.ok && a.conn.send(bytes.value);
	if (asked) {
		const _answered = await a.waitFor((): boolean => a.found(MessageKind.Foreground) !== null || a.closed, ANSWER_MS);
	}
	const answer = a.found(MessageKind.Foreground);
	a.conn.close();
	if (!bytes.ok) { return Result.err(tooOldToResume(a, socket)); }
	if (answer === null || answer.kind != MessageKind.Foreground) {
		return Result.err(`the server at ${socket} did not say what pane ${pane as int32} runs`);
	}
	return Result.ok([...answer.words]);
}

function tooOldToResume(a: Asker, socket: string): string {
	return `the server at ${socket} speaks protocol ${a.version}, too old to record a resume command; it records one after its next start`;
}

// An empty command forgets the one the server holds for the pane.
export async function askResume(
	socket: string,
	pane: PaneId,
	command: string[],
): Promise<Result<void, string>> {
	const a = try await greeted(socket);
	const bytes = encode({ kind: MessageKind.Resume, pane: pane, command: command }, a.version);
	if (!bytes.ok) {
		a.conn.close();
		return Result.err(tooOldToResume(a, socket));
	}
	if (!a.conn.send(bytes.value)) {
		a.conn.close();
		return Result.err(`could not send the resume command to ${socket}`);
	}
	a.say({ kind: MessageKind.AskStatus });
	const answered = await a.waitFor((): boolean =>
		a.found(MessageKind.Status) !== null || a.found(MessageKind.Refused) !== null || a.closed, ANSWER_MS);
	const refused = a.found(MessageKind.Refused);
	const confirmed = a.found(MessageKind.Status) !== null;
	a.conn.close();
	if (refused !== null && refused.kind == MessageKind.Refused) {
		return Result.err(`the server at ${socket} did not record the resume command: ${refused.reason}`);
	}
	return answered && confirmed ? Result.ok(null) :
		Result.err(`the server at ${socket} did not confirm the resume command`);
}

export function otherVersionAdvice(socket: string, reason: string, peer: PeerProgram | null): string {
	const said = `A Haro server of another version answers at ${socket} and keeps its shells (${reason}).`;
	if (peer === null || peer.path == "") {
		return `${said} Close its shells and stop it with the Haro it came from, then connect again.`;
	}
	if (peer.path.endsWith("/haro-server")) {
		return `${said} Close its shells and run ${peer.path} stop, then connect again.`;
	}
	return `${said} It is ${peer.path}, pid ${peer.pid}: close its shells, end it with kill ${peer.pid}, then connect again.`;
}

export async function otherVersion(socket: string): Promise<string | null> {
	const a = await dialed(socket);
	if (a === null) { return null; }
	const first: Message | null = a.got.length > 0 ? a.got[0] : null;
	if (first !== null && first.kind == MessageKind.Refused) {
		a.conn.close();
		return otherVersionAdvice(socket, first.reason, a.peer);
	}
	a.part();
	return null;
}

test "a window replaces only a server of an older release" {
	assert replaces({ build: "", release: "", version: 10, login: 0 }, "b2", "0.2.0"), "a server before protocol 11 is older";
	assert replaces({ build: "b1", release: "", version: 14, login: 0 }, "b2", "0.2.0"), "a server before protocol 15 is older";
	assert replaces({ build: "b1", release: "0.1.0", version: 15, login: 0 }, "b2", "0.2.0");
	assert !replaces({ build: "b3", release: "0.3.0", version: 15, login: 0 }, "b2", "0.2.0"), "a newer server stays";
	assert !replaces({ build: "b2", release: "0.2.0", version: 15, login: 0 }, "b2", "0.2.0"), "the same build stays";
	assert !replaces({ build: "b1", release: "0.2.0", version: 15, login: 0 }, "b2", "0.2.0"), "a development build of the same release replaces nothing";
	assert !replaces({ build: "b1", release: "0.1.0", version: 15, login: 0 }, "b2", ""), "a window without a release replaces nothing";
}
