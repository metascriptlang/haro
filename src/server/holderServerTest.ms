when (!windows) {
	import { exists, removeAll } from "std/fs";
	import { connectUnix, createUnixSocket, send as sendRaw } from "std/net";
	import { join } from "std/fs/path";
	import { tmpDir } from "std/os";
	import { append } from "../pty/bytes";
	import {
		GoodbyeMode,
		HOLDER_VERSION,
		HolderDecoder,
		HolderFrame,
		KIND_BYE,
		KIND_EXITED,
		KIND_OUTPUT,
		KIND_SPAWNED,
		KIND_SPAWN_FAILED,
		KIND_TAIL,
		KIND_WELCOME,
		PreviousMode,
		WelcomePayload,
		create,
		encodeDrain,
		encodeGoodbye,
		encodeHello,
		encodeInput,
		encodeRelease,
		encodeSpawn,
		holderFrame,
		parseExitedPayload,
		parseSpawnedPayload,
		parseWelcomePayload,
		push,
	} from "./holderProtocol";
	import { BACKLOG_BYTES, Holder, HolderSetup, start, stop } from "./holderServer";
	import { CloseReason, Connection, connectToUnix } from "./transport";

	@include("unistd.h");
	@include("signal.h");

	extern function getpid(): int32;
	extern function kill(pid: int32, sig: int32): int32;

	const WAIT_MS: number = 15000;
	const FIRST: uint32 = 1 as uint32;
	const SECOND: uint32 = 2 as uint32;
	const NO_SUPERVISION_MS: int32 = 600000;

	class Core {
		readonly conn: Connection;
		decoder: HolderDecoder = HolderDecoder.create();
		frames: HolderFrame[] = [];
		closed: boolean = false;
		broken: string = "";

		constructor(conn: Connection) { this.conn = conn; }
	}

	class Launches { at: float64[] = []; }

	let made: int32 = 0;

	function socketIn(): string {
		made += 1;
		return join(join(tmpDir(), `haro-hold-${getpid()}-${made}`), "h.sock");
	}

	function cleanUp(socket: string): void {
		const _removed = removeAll(socket.slice(0, socket.lastIndexOf("/")));
	}

	function setupAt(socket: string, graceMs: int32, launches: Launches): HolderSetup {
		return {
			socket: socket,
			build: "test-build",
			graceMs: graceMs,
			launchCore: (): void => { launches.at.push(performance.now()); },
			log: (line: string): void => {},
		};
	}

	function holding(socket: string, graceMs: int32 = NO_SUPERVISION_MS, launches: Launches = new Launches()): Holder {
		const started = Holder.start(setupAt(socket, graceMs, launches));
		if (!started.ok) { throw new Error(`no holder: ${started.error}`); }
		return started.value;
	}

	async function until(done: () => boolean, ms: number = WAIT_MS): Promise<boolean> {
		const deadline = Date.now() + ms;
		while (!done()) {
			if (Date.now() > deadline) { return false; }
			await sleepAsync(2);
		}
		return true;
	}

	function watched(c: Core): Core {
		c.conn.start((chunk: uint8[]): void => {
			const got = c.decoder.push(chunk);
			if (!got.ok) {
				c.broken = got.error.toString();
				return;
			}
			for (const f of got.value) { c.frames.push(f); }
		}, (why: CloseReason): void => { c.closed = true; });
		return c;
	}

	async function dial(socket: string): Promise<Core> {
		const got = await connectToUnix(socket, 2000);
		if (!got.ok) { throw new Error(`no connection to ${socket}`); }
		return watched(new Core(got.value));
	}

	function say(c: Core, frame: uint8[]): void {
		if (!c.conn.send(frame)) { throw new Error("frame not sent"); }
	}

	function hello(c: Core): void { say(c, encodeHello({ version: HOLDER_VERSION })); }

	function spawnFrame(pane: uint32, command: string): uint8[] {
		return encodeSpawn(pane, {
			commandLine: command,
			cols: 80,
			rows: 24,
			cwd: null,
			cellWidth: 0,
			cellHeight: 0,
			shellScripts: null,
			env: [],
		});
	}

	function framesOf(c: Core, kind: uint8, pane: uint32): HolderFrame[] {
		return c.frames.filter((f: HolderFrame): boolean => f.kind == kind && f.pane == pane);
	}

	function indexOf(c: Core, kind: uint8, pane: uint32): int32 {
		for (let i = 0; i < c.frames.length; i++) {
			if (c.frames[i].kind == kind && c.frames[i].pane == pane) { return i; }
		}
		return -1;
	}

	function bytesOf(c: Core, kind: uint8, pane: uint32): uint8[] {
		const out: uint8[] = [];
		for (const f of framesOf(c, kind, pane)) { out.append(f.payload); }
		return out;
	}

	function printed(c: Core, pane: uint32): string { return bytesOf(c, KIND_OUTPUT, pane).asString(); }

	async function welcomed(c: Core): Promise<WelcomePayload> {
		if (!(await until((): boolean => c.frames.length > 0))) { throw new Error("no welcome"); }
		if (c.frames[0].kind != KIND_WELCOME) { throw new Error(`frame ${c.frames[0].kind} before the welcome`); }
		const w = parseWelcomePayload(c.frames[0].payload);
		if (!w.ok) { throw new Error(w.error); }
		return w.value;
	}

	async function spawned(c: Core, pane: uint32, command: string): Promise<uint32> {
		say(c, spawnFrame(pane, command));
		if (!(await until((): boolean => framesOf(c, KIND_SPAWNED, pane).length > 0))) {
			throw new Error(`${command} not spawned`);
		}
		const s = parseSpawnedPayload(framesOf(c, KIND_SPAWNED, pane)[0].payload);
		if (!s.ok) { throw new Error(s.error); }
		return s.value.pid;
	}

	function ended(h: Holder): () => boolean {
		let done = false;
		h.finished.then((code: int32): void => { done = true; });
		return (): boolean => done;
	}

	test "a core's hello gets the welcome, then a spawned program's output as it is written" {
		const socket = socketIn();
		const h = holding(socket);
		const c = await dial(socket);
		hello(c);
		const w = await welcomed(c);
		assert w.version == HOLDER_VERSION && w.pid == (getpid() as uint32) && w.build == "test-build";
		assert w.previous == PreviousMode.None && !w.draining && w.panes.length == 0 && w.instance.length == 16;
		const pid = await spawned(c, FIRST, "printf live-output; sleep 5");
		assert (pid as int32) > 0;
		assert await until((): boolean => printed(c, FIRST).includes("live-output")), printed(c, FIRST);
		assert indexOf(c, KIND_SPAWNED, FIRST) < indexOf(c, KIND_OUTPUT, FIRST);
		h.stop();
		cleanUp(socket);
	}

	test "a core of another version, sending a frame this holder does not know, is welcomed and served" {
		const socket = socketIn();
		const h = holding(socket);
		const c = await dial(socket);
		say(c, encodeHello({ version: (HOLDER_VERSION + 1) as uint32 }));
		const w = await welcomed(c);
		assert w.version == HOLDER_VERSION;
		say(c, holderFrame(200 as uint8, FIRST, [1, 2, 3] as uint8[]));
		const pid = await spawned(c, FIRST, "printf other-version; sleep 5");
		assert (pid as int32) > 0;
		assert await until((): boolean => printed(c, FIRST).includes("other-version")), printed(c, FIRST);
		assert !c.closed && c.broken == "";
		h.stop();
		cleanUp(socket);
	}

	test "a crashed core leaves its programs running; the next gets their tail first, then live output" {
		const socket = socketIn();
		const h = holding(socket);
		const first = await dial(socket);
		hello(first);
		const _w = await welcomed(first);
		const pid = await spawned(first, FIRST, "printf first-words; cat");
		assert await until((): boolean => printed(first, FIRST).includes("first-words"));
		first.conn.close();
		assert await until((): boolean => h.core === null && h.previous == PreviousMode.Crash);
		const second = await dial(socket);
		hello(second);
		const w = await welcomed(second);
		assert w.previous == PreviousMode.Crash && w.panes.length == 1;
		assert w.panes[0].id == FIRST && w.panes[0].pid == pid && w.panes[0].exit === null;
		assert await until((): boolean => second.frames.length >= 2);
		assert second.frames[1].kind == KIND_TAIL && second.frames[1].pane == FIRST;
		assert second.frames[1].payload.asString().includes("first-words");
		say(second, encodeInput(FIRST, [..."again\n".asBytes()]));
		assert await until((): boolean => printed(second, FIRST).includes("again")), printed(second, FIRST);
		h.stop();
		cleanUp(socket);
	}

	test "a newer core's hello takes over: the older one is cut off, and the tail is kept for the newer" {
		const socket = socketIn();
		const h = holding(socket);
		const older = await dial(socket);
		hello(older);
		const _w = await welcomed(older);
		const _pid = await spawned(older, FIRST, "printf kept; cat");
		assert await until((): boolean => printed(older, FIRST).includes("kept"));
		const newer = await dial(socket);
		hello(newer);
		const w = await welcomed(newer);
		assert w.previous == PreviousMode.Crash;
		assert await until((): boolean => older.closed), "the older core was not cut off";
		const _late = older.conn.send(encodeInput(FIRST, [..."stale\n".asBytes()]));
		say(newer, encodeInput(FIRST, [..."fresh\n".asBytes()]));
		assert await until((): boolean => printed(newer, FIRST).includes("fresh"));
		assert !printed(newer, FIRST).includes("stale");
		assert bytesOf(newer, KIND_TAIL, FIRST).asString().includes("kept");
		h.stop();
		cleanUp(socket);
	}

	test "a handover: the next core's tail holds only what followed it, with no byte lost or repeated" {
		const socket = socketIn();
		const h = holding(socket);
		const leaving = await dial(socket);
		hello(leaving);
		const _w = await welcomed(leaving);
		const count = 600;
		const counter = `i=0; while [ $i -lt ${count} ]; do echo $i; i=$((i+1)); ` +
			`[ $((i % 20)) -eq 0 ] && sleep 0.02; done; echo END`;
		const _pid = await spawned(leaving, FIRST, counter);
		assert await until((): boolean => printed(leaving, FIRST).includes("\n40\r"));
		say(leaving, encodeGoodbye({ mode: GoodbyeMode.Handover }));
		assert await until((): boolean => indexOf(leaving, KIND_BYE, 0 as uint32) >= 0);
		assert await until((): boolean => leaving.closed), "the leaving core was not let go";
		assert leaving.frames[leaving.frames.length - 1].kind == KIND_BYE;
		await sleepAsync(100);
		const next = await dial(socket);
		hello(next);
		const w = await welcomed(next);
		assert w.previous == PreviousMode.Handover && w.panes.length == 1;
		assert await until((): boolean => indexOf(next, KIND_TAIL, FIRST) >= 0);
		const tail = bytesOf(next, KIND_TAIL, FIRST);
		assert tail.length > 0 && !tail.asString().startsWith("0\r\n"), tail.asString();
		const exitedEarly = w.panes[0].exit !== null;
		assert await until((): boolean => exitedEarly || indexOf(next, KIND_EXITED, FIRST) >= 0), printed(next, FIRST);
		const all: uint8[] = [];
		all.append(bytesOf(leaving, KIND_OUTPUT, FIRST));
		all.append(tail);
		all.append(bytesOf(next, KIND_OUTPUT, FIRST));
		let expected = "";
		for (let i = 0; i < count; i++) { expected += `${i}\n`; }
		expected += "END\n";
		const got = all.asString().replaceAll("\r", "");
		assert got == expected, `${got.length} bytes against ${expected.length}`;
		h.stop();
		cleanUp(socket);
	}

	test "a core that stops reading makes the program wait, and every byte arrives once it reads again" {
		const socket = socketIn();
		const h = holding(socket);
		const flooded = `${socket.slice(0, socket.lastIndexOf("/"))}/flooded`;
		const flood = 20 * 1024 * 1024;
		const fd = createUnixSocket();
		assert connectUnix(fd, socket) == 0;
		const greeting = encodeHello({ version: HOLDER_VERSION });
		assert sendRaw(fd, greeting) == greeting.length;
		const spawn = spawnFrame(FIRST, `head -c ${flood} /dev/zero | tr '\\0' x; touch ${flooded}`);
		assert sendRaw(fd, spawn) == spawn.length;
		assert await until((): boolean => {
			const core = h.core;
			return core !== null && core.conn.queued() > BACKLOG_BYTES;
		}), "the holder never fell behind";
		await sleepAsync(300);
		assert !exists(flooded), "the program ran on while its core read nothing";
		const c = watched(new Core(new Connection(fd)));
		assert await until((): boolean => indexOf(c, KIND_EXITED, FIRST) >= 0), `${printed(c, FIRST).length}`;
		assert bytesOf(c, KIND_OUTPUT, FIRST).length == flood;
		assert exists(flooded);
		h.stop();
		cleanUp(socket);
	}

	test "a program's exit reaches the core after its last output, with its code" {
		const socket = socketIn();
		const h = holding(socket);
		const c = await dial(socket);
		hello(c);
		const _w = await welcomed(c);
		const _pid = await spawned(c, FIRST, "head -c 300000 /dev/zero | tr '\\0' y; exit 3");
		assert await until((): boolean => indexOf(c, KIND_EXITED, FIRST) >= 0);
		let lastOutput: int32 = -1;
		for (let i = 0; i < c.frames.length; i++) {
			if (c.frames[i].kind == KIND_OUTPUT && c.frames[i].pane == FIRST) { lastOutput = i; }
		}
		assert lastOutput < indexOf(c, KIND_EXITED, FIRST);
		assert bytesOf(c, KIND_OUTPUT, FIRST).length == 300000;
		const exited = parseExitedPayload(framesOf(c, KIND_EXITED, FIRST)[0].payload);
		assert exited.ok && exited.value.exit.code == 3 && exited.value.exit.signal === null;
		h.stop();
		cleanUp(socket);
	}

	test "a shutdown ends the programs, says goodbye, and ends the holder" {
		const socket = socketIn();
		const h = holding(socket);
		const done = ended(h);
		const c = await dial(socket);
		hello(c);
		const _w = await welcomed(c);
		const one = await spawned(c, FIRST, "sleep 30");
		const two = await spawned(c, SECOND, "trap '' HUP; sleep 30");
		say(c, encodeGoodbye({ mode: GoodbyeMode.Shutdown }));
		assert await until(done), "the holder did not end";
		assert indexOf(c, KIND_BYE, 0 as uint32) >= 0;
		assert await until((): boolean => c.closed);
		assert kill(one as int32, 0) != 0 && kill(two as int32, 0) != 0, "a program outlived the shutdown";
		assert !exists(socket);
		cleanUp(socket);
	}

	test "a draining holder refuses new programs and ends once the last one is released" {
		const socket = socketIn();
		const h = holding(socket);
		const done = ended(h);
		const c = await dial(socket);
		hello(c);
		const _w = await welcomed(c);
		const _pid = await spawned(c, FIRST, "sleep 30");
		say(c, encodeDrain());
		say(c, spawnFrame(SECOND, "sleep 30"));
		assert await until((): boolean => framesOf(c, KIND_SPAWN_FAILED, SECOND).length > 0);
		assert !done() && h.draining;
		say(c, encodeRelease(FIRST));
		assert await until(done), "the drained holder did not end";
		cleanUp(socket);
	}

	test "with no core after the grace period the holder starts one, backing off while none comes" {
		const socket = socketIn();
		const launches = new Launches();
		const grace: int32 = 40;
		const h = holding(socket, grace, launches);
		const c = await dial(socket);
		hello(c);
		const _w = await welcomed(c);
		const _pid = await spawned(c, FIRST, "sleep 30");
		c.conn.close();
		assert await until((): boolean => h.core === null);
		const left = performance.now();
		assert await until((): boolean => launches.at.length >= 4, 5000), `${launches.at.length}`;
		const at = launches.at;
		assert at[0] - left >= (grace as float64) - 5;
		assert at[2] - at[1] > at[1] - at[0] && at[3] - at[2] > at[2] - at[1], `${at}`;
		const back = await dial(socket);
		hello(back);
		const _again = await welcomed(back);
		const before = launches.at.length;
		await sleepAsync(400);
		assert launches.at.length == before, "a core was started while one was attached";
		h.stop();
		cleanUp(socket);
	}

	test "a holder with no terminal and no core ends after the grace period" {
		const socket = socketIn();
		const launches = new Launches();
		const h = holding(socket, 40, launches);
		assert await until(ended(h), 2000), "the empty holder did not end";
		assert launches.at.length == 0;
		cleanUp(socket);
	}
}
