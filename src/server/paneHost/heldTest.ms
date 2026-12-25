import { ensureDir, readFile, removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { PaneId, cellRect } from "../../workspace/tree";
import { TermError } from "../../controller/term";
import { CommandKind, Workspace, WorkspaceCommand, apply, create } from "../../workspace/workspace";
import {
	HostLaunch, PaneHost, PaneSink, adopt, apply as applyEvent, busy, closeAll, contexts, dropUnclaimed, endHeld, expect, handover, looked, open, paneOf, reopen,
	snapshot, write,
} from "./index";
import { ProgramState } from "../../vt/programStatus";
import { MAX_SCREEN_BYTES, ScreenFormat } from "../protocol";
import { screenText } from "../screenRig";
import {
	GoodbyeMode,
	HOLDER_VERSION,
	HeldPane,
	HolderDecoder,
	HolderFrame,
	KIND_DRAIN,
	KIND_FOREGROUND,
	KIND_HELLO,
	KIND_INPUT,
	KIND_RELEASE,
	KIND_SPAWN,
	PreviousMode,
	create as decoder,
	encodeExited,
	encodeForegroundIs,
	encodeOutput,
	encodeSpawned,
	encodeTail,
	encodeWelcome,
	push,
} from "../holderProtocol";
import { Holder, start, stop } from "../holderServer";
import { Greeting, HolderLink, answersWithin, askForeground, goodbye, greet, open as openLink } from "../holderLink";
import { CloseReason, Connection, connectToUnix, listenUnix } from "../transport";
import { CoreLock, releaseCoreLock, takeCoreLock } from "../core";
import { closeLockFile, openLockFile, tryLock } from "../../process/fileLock";

when (windows) {
	@include("windows.h");
	@include("process.h");

	extern const SYNCHRONIZE: uint32;
	extern const WAIT_TIMEOUT: uint32;
	extern function getpid(): int32 from "_getpid";
	extern function OpenProcess(access: uint32, inherit: int32, pid: uint32): Ptr<void> | null;
	extern function WaitForSingleObject(handle: Ptr<void>, ms: uint32): uint32;
	extern function CloseHandle(handle: Ptr<void>): int32;

	const SHELL = "sh -m";

	function running(pid: int32): boolean {
		const process = OpenProcess(SYNCHRONIZE, 0, pid as uint32);
		if (process === null) { return false; }
		const waited = WaitForSingleObject(process, 0);
		const _closed = CloseHandle(process);
		return waited == WAIT_TIMEOUT;
	}
} else {
	@include("unistd.h");
	@include("signal.h");

	extern function getpid(): int32;
	extern function kill(pid: int32, sig: int32): int32;

	const SHELL = "exec sh -m";

	function running(pid: int32): boolean { return kill(pid, 0) == 0; }
}

const COLS: int32 = 80;
const ROWS: int32 = 24;
const WAIT_MS: float64 = 10000;
const NO_SUPERVISION_MS: int32 = 600000;

class Seen {
	printed: Map<int32, string> = new Map();
	exits: string = "";
	fatal: string = "";
	replaced: string = "";
}

let made: int32 = 0;

function socketIn(): string {
	made += 1;
	return join(join(tmpDir(), `haro-held-${getpid()}-${made}`), "h.sock");
}

function cleanUp(socket: string): void {
	const _removed = removeAll(socket.slice(0, socket.lastIndexOf("/")));
}

function sinkOf(seen: Seen): PaneSink {
	return {
		output: (pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64): void => {
			const id = pane as int32;
			seen.printed.set(id, (seen.printed.get(id) ?? "") + bytes.asString());
		},
		exit: (pane: PaneId, code: int32): void => { seen.exits += `${pane as int32}:${code} `; },
		failed: (pane: PaneId, failure: string): void => { seen.fatal += `${pane as int32}: ${failure}\n`; },
		room: (pane: PaneId): boolean => true,
		changed: (): void => {},
		replaced: (pane: PaneId): void => { seen.replaced += `${pane as int32} `; },
	};
}

class Rig {
	readonly socket: string;
	readonly holder: Holder;
	readonly link: HolderLink;
	readonly host: PaneHost;
	readonly seen: Seen = new Seen();
	readonly ws: Workspace;

	constructor(socket: string, holder: Holder, link: HolderLink, ws: Workspace) {
		this.socket = socket;
		this.holder = holder;
		this.link = link;
		this.ws = ws;
		this.host = PaneHost.open(
			{ command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false },
			sinkOf(this.seen), async (): Promise<Result<HolderLink, string>> => Result.ok(link));
	}
}

async function rig(): Promise<Rig> {
	const socket = socketIn();
	const held = Holder.start({
		socket: socket, build: "test-build", graceMs: NO_SUPERVISION_MS,
		launchCore: (): void => {}, log: (line: string): void => {},
	});
	if (!held.ok) { throw new Error(`no holder: ${held.error}`); }
	const conn = await connectToUnix(socket, 2000);
	if (!conn.ok) { throw new Error(`no connection to ${socket}`); }
	const link = await HolderLink.openLink(conn.value, (line: string): void => {}, socket);
	if (!link.ok) { throw new Error(`no link: ${link.error}`); }
	const ws = Workspace.create({ cols: 1, rows: 1 });
	if (!ws.ok) { throw new Error("no workspace"); }
	return new Rig(socket, held.value, link.value, ws.value);
}

async function ran(r: Rig, c: WorkspaceCommand): Promise<void> {
	const events = r.ws.apply(c, COLS, ROWS);
	if (!events.ok) {
		r.seen.fatal += `${c.kind.toString()}: ${events.error.toString()}\n`;
		return;
	}
	for (const e of events.value) {
		const refused = await r.host.applyEvent(e);
		if (refused !== null) { r.seen.fatal += `${e.kind.toString()}: ${refused.toString()}\n`; }
	}
}

async function until(done: () => boolean): Promise<boolean> {
	const deadline = performance.now() + WAIT_MS;
	while (!done()) {
		if (performance.now() > deadline) { return false; }
		await sleepAsync(5);
	}
	return true;
}

function printed(r: Rig, id: int32): string { return r.seen.printed.get(id) ?? ""; }

function typed(r: Rig, id: int32, text: string): boolean {
	return r.host.write(id as PaneId, [...text.asBytes()]);
}

function pidOf(r: Rig, id: int32): int32 {
	for (const pane of r.holder.panes) {
		if (pane.id == (id as uint32)) { return pane.pid() as int32; }
	}
	return -1;
}

when (!windows) {
	test "a pane opened with a holder runs its program there: its output reaches the pane, typing reaches the program, and the screen answers its queries" {
		const r = await rig();
		try {
			await ran(r, { kind: CommandKind.NewTab });
			assert r.host.paneOf(1 as PaneId) !== null, r.seen.fatal;
			assert r.holder.panes.length == 1;
			assert typed(r, 1, "echo held-$((6 * 7))\r");
			assert await until((): boolean => printed(r, 1).includes("held-42")), printed(r, 1);
			assert typed(r, 1, "stty -icanon -echo; printf '\\033[6n'; r=; while c=$(dd bs=1 count=1 2>/dev/null); [ \"$c\" != R ]; do r=\"$r$c\"; done; stty sane; echo \"got-${r#?}\"\r");
			assert await until((): boolean => printed(r, 1).includes("got-[")), printed(r, 1);
			assert typed(r, 1, "sleep 5\r");
			assert await until((): boolean => printed(r, 1).includes("sleep 5"));
			let isBusy = false;
			const deadline = performance.now() + WAIT_MS;
			while (!isBusy && performance.now() < deadline) {
				isBusy = await r.host.busy(1 as PaneId);
				await sleepAsync(20);
			}
			const asked = await r.link.askForeground(1 as uint32);
			assert isBusy, `the holder's foreground job did not make the pane busy: ${asked?.pgid} ${asked?.busy} ${asked?.foreground} child ${pidOf(r, 1)} ${printed(r, 1).slice(-200)}`;
			assert r.seen.fatal == "", r.seen.fatal;
		} finally {
			await r.link.goodbye(GoodbyeMode.Shutdown);
			await r.host.closeAll();
			r.holder.stop();
			cleanUp(r.socket);
		}
	}
}

// A holder that runs `panes`, each having printed "first words", and answers a
// spawn with what `spawned` returns, which may be nothing.
function fakeHolder(
	conn: Connection,
	panes: HeldPane[],
	spawned: (pane: uint32) => uint8[],
	heard: (f: HolderFrame) => void = (f: HolderFrame): void => {},
): void {
	const frames = HolderDecoder.decoder();
	conn.start((chunk: uint8[]): void => {
		const got = frames.push(chunk);
		if (!got.ok) { return; }
		for (const f of got.value) {
			heard(f);
			if (f.kind == KIND_HELLO) {
				const _welcomed = conn.send(encodeWelcome({
					version: HOLDER_VERSION, instance: "fake", pid: 1, build: "fake",
					draining: false, previous: PreviousMode.None, panes: panes, login: null,
				}));
				for (const p of panes) { const _t = conn.send(encodeTail(p.id, firstWords())); }
			} else if (f.kind == KIND_SPAWN) {
				const _ran = conn.send(spawned(f.pane));
			} else if (f.kind == KIND_FOREGROUND) {
				const _told = conn.send(encodeForegroundIs(f.pane, {
					pgid: 0, busy: false, foreground: "", unseen: false,
				}));
			}
		}
	}, (why: CloseReason): void => {});
}

function firstWords(): uint8[] { return [..."first words\r\n".asBytes()]; }

// A busy moment: in one write, that the program runs and what it did first.
// Pane 1 prints, any other exits.
function didAtOnce(pane: uint32): uint8[] {
	const did = pane == (1 as uint32)
		? encodeOutput(pane, firstWords())
		: encodeExited(pane, { exit: { code: 3, signal: null } });
	return [...encodeSpawned(pane, { pid: 9 }), ...did];
}

test "what a held program prints, or that it exits, in the same moment it starts reaches its pane" {
	const socket = socketIn();
	const listening = listenUnix(socket, {
		accepted: (c: Connection): void => { fakeHolder(c, [], didAtOnce); },
		failed: (): void => {},
	});
	assert listening.ok;
	const conn = await connectToUnix(socket, 2000);
	assert conn.ok;
	const link = await HolderLink.openLink(conn.value, (line: string): void => {}, socket);
	assert link.ok;
	const seen = new Seen();
	const host = PaneHost.open(
		{ command: "quiet", shellScripts: null, startIn: tmpDir(), originCwd: false },
		sinkOf(seen), async (): Promise<Result<HolderLink, string>> => link);
	const ws = Workspace.create({ cols: 1, rows: 1 });
	assert ws.ok;
	try {
		for (let i = 0; i < 2; i++) {
			const events = ws.value.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
			assert events.ok;
			for (const e of events.value) { assert (await host.applyEvent(e)) === null, seen.fatal; }
		}
		assert await until((): boolean => (seen.printed.get(1) ?? "").includes("first words")),
			`the pane shows nothing: ${seen.fatal}`;
		assert await until((): boolean => seen.exits == "2:3 "), `exits ${seen.exits}`;
	} finally {
		link.value.relink = null;
		await host.closeAll();
		conn.value.close();
		listening.value.close();
		cleanUp(socket);
	}
}

test "a held program's exit ends its pane with its code, and closing a pane ends its program in the holder" {
	const r = await rig();
	try {
		await ran(r, { kind: CommandKind.NewTab });
		await ran(r, { kind: CommandKind.NewTab });
		assert r.holder.panes.length == 2, r.seen.fatal;
		assert typed(r, 1, "exit 3\r");
		assert await until((): boolean => r.seen.exits.includes("1:3 ")), r.seen.exits;
		assert await until((): boolean => r.holder.panes.every((p): boolean => p.id != (1 as uint32))),
			"the holder still keeps the exited program";
		const second = pidOf(r, 2);
		assert second > 0;
		await ran(r, { kind: CommandKind.ClosePane, pane: 2 as PaneId });
		assert await until((): boolean => r.holder.panes.every((p): boolean => p.id != (2 as uint32)));
		assert await until((): boolean => !running(second)), "the closed pane's program still runs";
	} finally {
		await r.link.goodbye(GoodbyeMode.Shutdown);
		await r.host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a server that says goodbye ends its programs, and one that vanishes leaves them running in the holder" {
	const gone = await rig();
	let kept = -1;
	try {
		await ran(gone, { kind: CommandKind.NewTab });
		kept = pidOf(gone, 1);
		assert kept > 0, gone.seen.fatal;
		gone.link.relink = null;
		gone.link.conn.close();
		await sleepAsync(200);
		assert gone.holder.panes.length == 1 && running(kept), "the program ended with its server";
	} finally {
		gone.holder.stop();
		cleanUp(gone.socket);
	}

	const r = await rig();
	try {
		await ran(r, { kind: CommandKind.NewTab });
		const pid = pidOf(r, 1);
		assert pid > 0, r.seen.fatal;
		await r.link.goodbye(GoodbyeMode.Shutdown);
		assert await until((): boolean => !running(pid)), "the program outlived a shutdown";
		assert (await r.holder.finished) == 0;
	} finally {
		await r.host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
	}
}

when (!windows) {
	test "stopping hangs up, terminates and at last kills every held program, then lets the holder exit" {
		const r = await rig();
		try {
			await ran(r, { kind: CommandKind.NewTab });
			assert typed(r, 1, "trap '' HUP TERM; echo deaf-$((2 + 3))\r");
			assert await until((): boolean => printed(r, 1).includes("deaf-5")), printed(r, 1);
			const pid = pidOf(r, 1);
			const began = performance.now();
			await r.host.endHeld();
			const took = performance.now() - began;
			assert !running(pid), "a program that ignores HUP and TERM outlived the stop";
			assert took >= 900 && took < 4000, `the stop took ${took} ms`;
			assert (await r.holder.finished) == 0;
		} finally {
			await r.host.closeAll();
			r.holder.stop();
			cleanUp(r.socket);
		}
	}
}

test "a pane closed while its program starts leaves no program in the holder" {
	const r = await rig();
	try {
		const opened = r.ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
		assert opened.ok;
		if (!opened.ok) { return; }
		const starts = opened.value.map((e): Promise<TermError | null> => r.host.applyEvent(e));
		const closed = r.ws.apply({ kind: CommandKind.ClosePane, pane: 1 as PaneId }, COLS, ROWS);
		assert closed.ok;
		if (closed.ok) {
			for (const e of closed.value) { const _r = await r.host.applyEvent(e); }
		}
		for (const s of starts) { const _s = await s; }
		assert r.host.paneOf(1 as PaneId) === null;
		assert await until((): boolean => r.holder.panes.length == 0), "the late program still runs";
	} finally {
		await r.link.goodbye(GoodbyeMode.Shutdown);
		await r.host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
	}
}

async function linked(socket: string): Promise<HolderLink> {
	const conn = await connectToUnix(socket, 2000);
	if (!conn.ok) { throw new Error(`no connection to ${socket}`); }
	const link = await HolderLink.openLink(conn.value, (line: string): void => {}, socket);
	if (!link.ok) { throw new Error(`no link: ${link.error}`); }
	return link.value;
}

// The next server: a fresh host that adopts what the holder kept, on a workspace naming the same panes.
async function nextServer(r: Rig, screens: string): Promise<PaneHost> {
	const link = await linked(r.socket);
	const host = PaneHost.open(
		{ command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false },
		sinkOf(r.seen), async (): Promise<Result<HolderLink, string>> => Result.err("no new holder in this test"), screens);
	host.adopt([link]);
	const ws = Workspace.create({ cols: 1, rows: 1 });
	if (!ws.ok) { throw new Error("no workspace"); }
	const events = ws.value.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
	if (events.ok) {
		for (const e of events.value) {
			const refused = await host.applyEvent(e);
			if (refused !== null) { r.seen.fatal += `adopt: ${refused.toString()}\n`; }
		}
	}
	return host;
}

async function screenOf(h: PaneHost): Promise<string> {
	const shot = await h.snapshot(1 as PaneId, ScreenFormat.VtBytes, MAX_SCREEN_BYTES);
	return shot.ok ? screenText(shot.value.format, shot.value.bytes, COLS, ROWS) : "";
}

test "a planned restart hands the running shell over: the next server adopts it with its exact screen, and ends a terminal no pane claims" {
	const r = await rig();
	const screens = `${r.socket.slice(0, r.socket.lastIndexOf("/"))}/screens`;
	let next: PaneHost | null = null;
	try {
		const first = PaneHost.open(
			{ command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false },
			sinkOf(r.seen), async (): Promise<Result<HolderLink, string>> => Result.ok(r.link), screens);
		const events = r.ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
		assert events.ok;
		if (events.ok) { for (const e of events.value) { const _o = await first.applyEvent(e); } }
		const split = r.ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
		if (split.ok) { for (const e of split.value) { const _o = await first.applyEvent(e); } }
		assert r.holder.panes.length == 2, r.seen.fatal;
		assert first.write(1 as PaneId, [..."MARK=kept-$((3 * 4)); echo before-$((5 + 2))\r".asBytes()]);
		assert await until((): boolean => (r.seen.printed.get(1) ?? "").includes("before-7"));
		const orphan = pidOf(r, 2);
		await first.handover();
		await first.closeAll();
		const n = await nextServer(r, screens);
		next = n;
		assert n.paneOf(1 as PaneId) !== null, r.seen.fatal;
		assert (await screenOf(n)).includes("before-7"), "the saved screen did not come back";
		assert n.dropUnclaimed() == 1;
		assert await until((): boolean => !running(orphan)), "an unclaimed program still runs";
		r.seen.printed.set(1, "");
		assert n.write(1 as PaneId, [..."echo got-$MARK\r".asBytes()]);
		assert await until((): boolean => (r.seen.printed.get(1) ?? "").includes("got-kept-12")), r.seen.printed.get(1) ?? "";
	} finally {
		if (next !== null) { await next.endHeld(); await next.closeAll(); }
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a planned restart keeps a pane's agent status: the next server puts back its kept reports before the tail" {
	const r = await rig();
	const screens = `${r.socket.slice(0, r.socket.lastIndexOf("/"))}/screens`;
	const launch: HostLaunch = { command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false };
	let next: PaneHost | null = null;
	try {
		const first = PaneHost.open(launch, sinkOf(r.seen), async (): Promise<Result<HolderLink, string>> => Result.ok(r.link), screens);
		const events = r.ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
		if (events.ok) { for (const e of events.value) { const _o = await first.applyEvent(e); } }
		assert first.write(1 as PaneId, [..."printf '\\033]7501;state=blocked:kind=question:app=build:title=QnVpbGQ=\\007'\r".asBytes()]);
		assert await until((): boolean => (first.contexts()[0]?.programs.length ?? 0) == 1), r.seen.fatal;
		const kept = first.contexts()[0];
		await first.handover();
		await first.closeAll();
		const n = PaneHost.open(launch, sinkOf(r.seen),
			async (): Promise<Result<HolderLink, string>> => Result.err("no new holder in this test"), screens);
		next = n;
		n.adopt([await linked(r.socket)]);
		const refused = await n.reopen(1 as PaneId, { x: 0, y: 0, cols: COLS, rows: ROWS }, "", kept);
		assert refused === null, r.seen.fatal;
		const back = n.contexts()[0];
		assert back.programs.length == 1, `the agent status did not come back: ${back.programs.length} report(s)`;
		assert back.programs[0].state == ProgramState.Blocked && back.programs[0].app == "build";
	} finally {
		if (next !== null) { await next.endHeld(); await next.closeAll(); }
		r.holder.stop();
		cleanUp(r.socket);
	}
}

const TURN = "printf '\\033]7501;state=working:app=build\\007\\033]7501;state=done:app=build\\007'\r";

test "a server that vanished leaves its pane's agent status: the next server counts the turn that was running, not the ones already counted" {
	const r = await rig();
	const launch: HostLaunch = { command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false };
	let next: PaneHost | null = null;
	try {
		await ran(r, { kind: CommandKind.NewTab });
		assert typed(r, 1, TURN) && typed(r, 1, TURN);
		assert await until((): boolean => (r.host.contexts()[0]?.turns ?? 0) == 2), r.seen.fatal;
		let kept = r.host.contexts()[0];
		kept.turns = 5;
		kept.seen = 5;
		kept.programs[0].state = ProgramState.Working;
		r.link.relink = null;
		r.link.conn.close();
		await sleepAsync(100);
		const n = PaneHost.open(launch, sinkOf(r.seen),
			async (): Promise<Result<HolderLink, string>> => Result.err("no new holder in this test"), "");
		next = n;
		n.adopt([await linked(r.socket)]);
		const refused = await n.reopen(1 as PaneId, { x: 0, y: 0, cols: COLS, rows: ROWS }, "", kept);
		assert refused === null, r.seen.fatal;
		assert await until((): boolean => (n.contexts()[0]?.turns ?? 0) == 6),
			`turns ${n.contexts()[0]?.turns ?? 0}`;
		const back = n.contexts()[0];
		assert back.seen == 5 && back.programs.length == 1 && back.programs[0].state == ProgramState.Done;
	} finally {
		if (next !== null) { await next.endHeld(); await next.closeAll(); }
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a server that vanished is taken over too: the next server adopts the shell and rebuilds its screen from the holder's tail" {
	const r = await rig();
	let next: PaneHost | null = null;
	try {
		await ran(r, { kind: CommandKind.NewTab });
		assert typed(r, 1, "MARK=crash-$((6 * 6)); echo seen-$((4 + 4))\r");
		assert await until((): boolean => printed(r, 1).includes("seen-8"));
		r.link.relink = null;
		r.link.conn.close();
		await sleepAsync(100);
		const n = await nextServer(r, "");
		next = n;
		assert n.paneOf(1 as PaneId) !== null, r.seen.fatal;
		const deadline = performance.now() + WAIT_MS;
		let screen = "";
		while (!screen.includes("seen-8") && performance.now() < deadline) {
			screen = await screenOf(n);
			await sleepAsync(20);
		}
		assert screen.includes("seen-8"), `the tail did not rebuild the screen: ${screen}`;
		r.seen.printed.set(1, "");
		assert n.write(1 as PaneId, [..."echo got-$MARK\r".asBytes()]);
		assert await until((): boolean => printed(r, 1).includes("got-crash-36")), printed(r, 1);
	} finally {
		if (next !== null) { await next.endHeld(); await next.closeAll(); }
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a link this server broke is taken back: the shell runs on with the same pid, its screen comes back from the tail, and typing reaches it" {
	const r = await rig();
	try {
		await ran(r, { kind: CommandKind.NewTab });
		assert typed(r, 1, "MARK=relinked-$((7 * 7)); echo before-$((1 + 1))\r");
		assert await until((): boolean => printed(r, 1).includes("before-2")), printed(r, 1);
		assert typed(r, 1, TURN) && typed(r, 1, TURN);
		assert await until((): boolean => (r.host.contexts()[0]?.turns ?? 0) == 2), r.seen.fatal;
		assert r.host.looked(1 as PaneId, 2);
		const pid = pidOf(r, 1);
		r.link.conn.close();
		assert await until((): boolean => r.seen.replaced == "1 "), r.seen.fatal;
		assert await until((): boolean => {
			const c = r.host.contexts()[0];
			return c.turns == 2 && c.seen == 2 && c.programs.length == 1;
		}), "the agent's seen turns did not come back";
		assert pidOf(r, 1) == pid && r.seen.exits == "", `pid ${pidOf(r, 1)} was ${pid}, exits ${r.seen.exits}`;
		assert (await screenOf(r.host)).includes("before-2"), "the tail did not rebuild the screen";
		r.seen.printed.set(1, "");
		assert typed(r, 1, "echo got-$MARK\r");
		assert await until((): boolean => printed(r, 1).includes("got-relinked-49")), printed(r, 1);
	} finally {
		await r.host.endHeld();
		await r.host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a link lost again within the gap is left alone: its program runs on for the next server, and a stop still ends it" {
	const r = await rig();
	try {
		await ran(r, { kind: CommandKind.NewTab });
		const pid = pidOf(r, 1);
		assert pid > 0, r.seen.fatal;
		r.link.conn.close();
		assert await until((): boolean => r.seen.replaced == "1 "), r.seen.fatal;
		r.host.paneOf(1 as PaneId)?.link?.conn.close();
		await sleepAsync(200);
		assert r.seen.replaced == "1 " && r.seen.exits == "" && running(pid), `replaced ${r.seen.replaced}, exits ${r.seen.exits}`;
		assert r.host.disconnected.size == 1;
		await r.host.endHeld();
		assert await until((): boolean => !running(pid)), "the stop did not reach the holder left alone";
		assert (await r.holder.finished) == 0;
	} finally {
		await r.host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a pane opened while a lost holder is linked again starts in a new holder once the old one proves gone" {
	const r = await rig();
	const spares: Holder[] = [];
	const spareSockets: string[] = [];
	let first = true;
	const host = PaneHost.open(
		{ command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false },
		sinkOf(r.seen), async (): Promise<Result<HolderLink, string>> => {
			if (first) {
				first = false;
				return Result.ok(r.link);
			}
			const socket = socketIn();
			spareSockets.push(socket);
			const held = Holder.start({
				socket: socket, build: "test-build", graceMs: NO_SUPERVISION_MS,
				launchCore: (): void => {}, log: (line: string): void => {},
			});
			if (!held.ok) { return Result.err(held.error); }
			spares.push(held.value);
			const conn = await connectToUnix(socket, 2000);
			if (!conn.ok) { return Result.err(`no connection to ${socket}`); }
			return await HolderLink.openLink(conn.value, (line: string): void => {}, socket);
		});
	try {
		const opened = r.ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
		if (opened.ok) { for (const e of opened.value) { const _o = await host.applyEvent(e); } }
		assert pidOf(r, 1) > 0, r.seen.fatal;
		r.holder.stop();
		r.link.conn.close();
		const next = r.ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
		if (next.ok) {
			for (const e of next.value) {
				const refused = await host.applyEvent(e);
				if (refused !== null) { r.seen.fatal += `${e.kind.toString()}: ${refused.toString()}\n`; }
			}
		}
		assert !r.seen.fatal.includes("no holder"), r.seen.fatal;
		assert spares.length == 1 && spares[0].panes.length == 1, `${spares.length} new holder(s): ${r.seen.fatal}`;
	} finally {
		await host.endHeld();
		await host.closeAll();
		r.holder.stop();
		for (const spare of spares) { spare.stop(); }
		cleanUp(r.socket);
		for (const socket of spareSockets) { cleanUp(socket); }
	}
}

test "a program whose start the lost link never confirmed still opens its pane: the holder ran it already, or is asked again" {
	const socket = socketIn();
	const unanswered: uint32[] = [];
	let links = 0;
	const listening = listenUnix(socket, {
		accepted: (c: Connection): void => {
			links += 1;
			if (links == 1) {
				fakeHolder(c, [], (pane: uint32): uint8[] => {
					unanswered.push(pane);
					return [];
				});
			} else {
				fakeHolder(c, [{ id: 1, pid: 9, cols: COLS, rows: ROWS, exit: null }], didAtOnce);
			}
		},
		failed: (): void => {},
	});
	assert listening.ok;
	const conn = await connectToUnix(socket, 2000);
	assert conn.ok;
	const link = await HolderLink.openLink(conn.value, (line: string): void => {}, socket);
	assert link.ok;
	const seen = new Seen();
	const host = PaneHost.open(
		{ command: "quiet", shellScripts: null, startIn: tmpDir(), originCwd: false },
		sinkOf(seen), async (): Promise<Result<HolderLink, string>> => link);
	const _none = host.dropUnclaimed();
	const rect = cellRect(0, 0, COLS, ROWS);
	try {
		const starts = [1, 2].map((id: int32): Promise<TermError | null> =>
			host.reopen(id as PaneId, rect, ""));
		assert await until((): boolean => unanswered.length == 2), seen.fatal;
		conn.value.close();
		for (const start of starts) { assert (await start) === null, seen.fatal; }
		assert await until((): boolean => (seen.printed.get(1) ?? "").includes("first words")),
			`the running program's pane shows nothing: ${seen.fatal}`;
		assert await until((): boolean => seen.exits == "2:3 "), `exits ${seen.exits}`;
		const taken = host.paneOf(1 as PaneId)?.link ?? null;
		assert taken !== null && taken !== link.value && !taken.closed;
	} finally {
		for (const l of host.links) {
			l.relink = null;
			l.conn.close();
		}
		await host.closeAll();
		listening.value.close();
		cleanUp(socket);
	}
}

// A holder that keeps its link open and answers only the hello, as one another
// process suspended does.
class SilentHolder {
	readonly socket: string = socketIn();
	heard: string = "";
	conn: Connection | null = null;

	async linked(): Promise<HolderLink> {
		const listening = listenUnix(this.socket, {
			accepted: (c: Connection): void => {
				this.conn = c;
				this.hear(c);
			},
			failed: (): void => {},
		});
		if (!listening.ok) { throw new Error(`no listener at ${this.socket}`); }
		const conn = await connectToUnix(this.socket, 2000);
		if (!conn.ok) { throw new Error(`no connection to ${this.socket}`); }
		const link = await HolderLink.openLink(conn.value, (line: string): void => {}, this.socket);
		if (!link.ok) { throw new Error(`no link: ${link.error}`); }
		listening.value.close();
		link.value.answerMs = 50;
		return link.value;
	}

	hear(c: Connection): void {
		const frames = HolderDecoder.decoder();
		c.start((chunk: uint8[]): void => {
			const got = frames.push(chunk);
			if (!got.ok) { return; }
			for (const f of got.value) {
				if (f.kind == KIND_HELLO) {
					const _welcomed = c.send(encodeWelcome({
						version: HOLDER_VERSION, instance: "silent", pid: 1, build: "silent",
						draining: false, previous: PreviousMode.None, panes: [], login: null,
					}));
				} else {
					this.heard += `${f.kind}:${f.pane} `;
				}
			}
		}, (why: CloseReason): void => {});
	}
}

test "a question a holder leaves unanswered is let go, and no other is asked until the holder sends something" {
	const silent = new SilentHolder();
	const link = await silent.linked();
	try {
		assert (await link.askForeground(1 as uint32)) === null;
		assert link.silent;
		assert (await link.askForeground(2 as uint32)) === null;
		assert await until((): boolean => silent.heard != "");
		assert silent.heard == `${KIND_FOREGROUND}:1 `, silent.heard;
		assert silent.conn!.send(encodeForegroundIs(1 as uint32, { pgid: 7, busy: true, foreground: "", unseen: false }));
		assert await until((): boolean => !link.silent);
		const asked = link.askForeground(2 as uint32);
		assert silent.conn!.send(encodeForegroundIs(2 as uint32, { pgid: 8, busy: true, foreground: "", unseen: false }));
		assert (await asked)?.pgid == 8;
	} finally {
		link.conn.close();
		cleanUp(silent.socket);
	}
}

test "a pane whose holder does not answer starts in a new holder, and the old one ends its program if it starts it late" {
	const r = await rig();
	const silent = new SilentHolder();
	const old = await silent.linked();
	const links = [old, r.link];
	const host = PaneHost.open(
		{ command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false },
		sinkOf(r.seen), async (): Promise<Result<HolderLink, string>> => Result.ok(links.shift()!));
	try {
		const refused = await host.reopen(1 as PaneId, cellRect(0, 0, COLS, ROWS), "");
		assert refused === null, refused?.toString() ?? "";
		assert r.seen.fatal == "", r.seen.fatal;
		assert pidOf(r, 1) > 0;
		assert host.paneOf(1 as PaneId)?.link === r.link;
		assert await until((): boolean => silent.heard.includes(`${KIND_DRAIN}:`)), silent.heard;
		assert silent.conn!.send(encodeSpawned(1 as uint32, { pid: 9 }));
		assert await until((): boolean => silent.heard.includes(`${KIND_RELEASE}:1 `)), silent.heard;
		assert running(pidOf(r, 1));
	} finally {
		old.conn.close();
		await r.link.goodbye(GoodbyeMode.Shutdown);
		await host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
		cleanUp(silent.socket);
	}
}

// A holder that takes connections and reads none of them, as a suspended one.
class Suspended {
	readonly socket: string = socketIn();
	readonly seen: Seen = new Seen();
	readonly host: PaneHost;
	conns: Connection[] = [];
	heard: string = "";
	started: int32 = 0;
	stopListening: () => void = (): void => {};

	constructor() {
		this.host = PaneHost.open(
			{ command: SHELL, shellScripts: null, startIn: tmpDir(), originCwd: false },
			sinkOf(this.seen), async (): Promise<Result<HolderLink, string>> => {
				this.started += 1;
				return Result.err("no new holder in this test");
			});
	}

	// The next server's start: it does not hear from the holder, and reopens pane 1.
	async kept(): Promise<Greeting> {
		const listening = listenUnix(this.socket, {
			accepted: (c: Connection): void => { this.conns.push(c); },
			failed: (): void => {},
		});
		if (!listening.ok) { throw new Error(`no listener at ${this.socket}`); }
		this.stopListening = (): void => { listening.value.close(); };
		const conn = await connectToUnix(this.socket, 2000);
		if (!conn.ok) { throw new Error(`no connection to ${this.socket}`); }
		const greeting = HolderLink.greet(conn.value, (line: string): void => {}, this.socket);
		if (await greeting.answersWithin(30)) { throw new Error("the holder answered"); }
		this.host.expect([greeting]);
		const refused = await this.host.reopen(1 as PaneId, cellRect(0, 0, COLS, ROWS), "", null, this.socket);
		if (refused !== null) { throw new Error(`pane 1 did not reopen: ${refused.toString()}`); }
		const _dropped = this.host.dropUnclaimed();
		return greeting;
	}

	wakes(): void {
		const pane = (id: uint32): HeldPane =>
			({ id: id, pid: 9, cols: COLS, rows: ROWS, exit: null });
		fakeHolder(this.conns[0], [pane(1 as uint32), pane(2 as uint32)], didAtOnce,
			(f: HolderFrame): void => { this.heard += `${f.kind}:${f.pane} `; });
	}
}

test "a pane whose holder has not answered a new server waits for it: no second program starts, nothing typed reaches the first, and the first comes back when the holder answers" {
	const held = new Suspended();
	const greeting = await held.kept();
	try {
		assert held.started == 0 && held.host.paneOf(1 as PaneId) !== null;
		assert (await screenOf(held.host)).includes("does not answer");
		assert await held.host.busy(1 as PaneId);
		assert held.host.write(1 as PaneId, [..."lost\r".asBytes()]);
		assert held.seen.replaced == "";
		held.wakes();
		assert await until((): boolean => held.seen.replaced == "1 "), held.seen.replaced;
		const back = await screenOf(held.host);
		assert back.includes("first words") && !back.includes("does not answer"), back;
		assert held.started == 0 && held.seen.exits == "", held.seen.exits;
		assert await until((): boolean => held.heard.includes(`${KIND_RELEASE}:2 `)), held.heard;
		assert !held.heard.includes(`${KIND_INPUT}:`) && !held.heard.includes(`${KIND_RELEASE}:1 `), held.heard;
		assert held.host.write(1 as PaneId, [..."x".asBytes()]);
		assert await until((): boolean => held.heard.includes(`${KIND_INPUT}:1 `)), held.heard;
	} finally {
		greeting.link.conn.close();
		held.stopListening();
		await held.host.closeAll();
		cleanUp(held.socket);
	}
}

test "a holder that goes before it answers a new server takes its pane's program with it: the pane ends as killed" {
	const held = new Suspended();
	const _greeting = await held.kept();
	try {
		held.stopListening();
		cleanUp(held.socket);
		held.conns[0].close();
		assert await until((): boolean => held.seen.exits == "1:137 "), held.seen.exits;
		assert held.started == 0;
	} finally {
		await held.host.closeAll();
	}
}

test "a stop that begins while a lost link is being taken back still ends that holder's programs" {
	const r = await rig();
	try {
		await ran(r, { kind: CommandKind.NewTab });
		const pid = pidOf(r, 1);
		assert pid > 0, r.seen.fatal;
		r.link.conn.close();
		await r.host.endHeld();
		assert await until((): boolean => !running(pid)), "the program outlived a stop that met a relink";
		assert (await r.holder.finished) == 0;
	} finally {
		await r.host.closeAll();
		r.holder.stop();
		cleanUp(r.socket);
	}
}

test "a holder that exits takes its programs with it: the pane ends as killed" {
	const r = await rig();
	try {
		await ran(r, { kind: CommandKind.NewTab });
		assert pidOf(r, 1) > 0, r.seen.fatal;
		r.holder.stop();
		assert await until((): boolean => r.seen.exits == "1:137 "), r.seen.exits;
		assert r.seen.replaced == "";
	} finally {
		await r.host.closeAll();
		cleanUp(r.socket);
	}
}

when (linux) {
	test "a program that ignores the hangup of its dead holder is ended, and one from a pane closed before is not" {
		const r = await rig();
		const deaf = "(trap '' HUP TERM; exec sleep 60) & echo deaf-$!-\r";
		const pidIn = (id: int32): int32 =>
			parseInt(printed(r, id).split("deaf-").at(-1)?.split("-")[0] ?? "") as int32;
		const started = (id: int32): boolean => pidIn(id) > 0;
		try {
			await ran(r, { kind: CommandKind.NewTab });
			await ran(r, { kind: CommandKind.NewTab });
			assert typed(r, 1, deaf) && typed(r, 2, deaf);
			assert await until((): boolean => started(1) && started(2)), printed(r, 1);
			const left = pidIn(1);
			const closedBefore = pidIn(2);
			await ran(r, { kind: CommandKind.ClosePane, pane: 2 as PaneId });
			assert await until((): boolean => r.holder.panes.length == 1);
			assert running(left) && running(closedBefore), `${left} ${closedBefore}`;
			r.holder.stop();
			assert await until((): boolean => !running(left)), "a program outlived its dead holder";
			assert running(closedBefore), "the sweep ended a program its pane's close left alone";
			const _ended = kill(closedBefore, 9);
		} finally {
			await r.host.closeAll();
			cleanUp(r.socket);
		}
	}
}

test "one core holds its lock until it lets go, and the lock names its socket" {
	const socket = socketIn();
	const dir = socket.slice(0, socket.lastIndexOf("/"));
	assert ensureDir(dir).ok;
	try {
		const lockPath = `${dir}/core.lock`;
		assert takeCoreLock(lockPath, socket) == CoreLock.Taken;
		const named = readFile(lockPath);
		assert named.ok && named.value == socket;
		const other = openLockFile(lockPath);
		assert other !== null;
		assert !tryLock(other).ok, "a second core took the lock";
		releaseCoreLock();
		assert tryLock(other).ok;
		closeLockFile(other);
	} finally {
		cleanUp(socket);
	}
}
