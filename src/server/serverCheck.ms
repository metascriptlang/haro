import { argv, env, exit, pid } from "std/process";
import { ChildProcess, ChildStream, spawn } from "std/process/child";
import { exists, mkdirExclusive, readFile, removeAll } from "std/fs";
import { tmpDir } from "std/os";
import { sleepAsync } from "std/core/promise";
import { PaneId } from "../workspace/tree";
import { PaneContext } from "../workspace/paneContext";
import { ProgramReport } from "../vt/programStatus";
import { Decoder, Message, MessageKind, PROTOCOL_VERSION, Role, encode, push } from "./protocol";

interface Ran {
	code: int64;
	out: string;
}

function ran(program: string, args: string[]): Ran {
	const started = spawn(program, args, { mergeStderr: true });
	if (!started.ok) { return { code: -1, out: started.error.message }; }
	const child = started.value;
	let out = "";
	while (true) {
		const got = child.read(ChildStream.Stdout, 30000);
		if (!got.ok || got.value.ended) { break; }
		out += got.value.data;
	}
	const status = child.wait(30000);
	return { code: status.ok ? status.value.code : -1, out };
}

function lineAfter(out: string, prefix: string): string {
	for (const line of out.split("\n")) {
		if (line.startsWith(prefix)) { return line.slice(prefix.length).trim(); }
	}
	return "";
}

function frameOf(m: Message): string {
	const bytes = encode(m);
	if (!bytes.ok) { throw new Error(`cannot encode ${m.kind}`); }
	return bytes.value.map((b: uint8): string => String.fromCharCode(b)).join("");
}

function attachFrames(): string {
	return frameOf({ kind: MessageKind.Hello, version: PROTOCOL_VERSION, role: Role.Window, cols: 80, rows: 24, vtBuild: "" }) +
		frameOf({ kind: MessageKind.Attach });
}

async function pauseSeen(window: ChildProcess): Promise<boolean> {
	const d = Decoder.create();
	const deadline = Date.now() + 10000;
	while (Date.now() < deadline) {
		const got = window.readBytes(ChildStream.Stdout, 1000);
		if (!got.ok || got.value.ended) { return false; }
		const ms = d.push([...got.value.data]);
		if (!ms.ok) { return false; }
		if (ms.value.some((m: Message): boolean => m.kind == MessageKind.Pause)) { return true; }
	}
	return false;
}

async function statusSeen(window: ChildProcess): Promise<boolean> {
	const d = Decoder.create();
	const deadline = Date.now() + 10000;
	while (Date.now() < deadline) {
		const got = window.readBytes(ChildStream.Stdout, 1000);
		if (!got.ok || got.value.ended) { return false; }
		const ms = d.push([...got.value.data]);
		if (!ms.ok) { return false; }
		for (const m of ms.value) {
			if (m.kind == MessageKind.Layout && m.contexts.some((c: PaneContext): boolean =>
				c.pane == (1 as PaneId) && c.programs.some((r: ProgramReport): boolean => r.app == "check"))) { return true; }
		}
	}
	return false;
}

function exitOf(program: string, args: string[]): int64 {
	const started = spawn(program, args);
	if (!started.ok) { return -1; }
	const status = started.value.wait(30000);
	return status.ok ? status.value.code : -1;
}

class Check {
	bin: string;
	state: string;
	fails: int32 = 0;

	constructor(bin: string, state: string) {
		this.bin = bin;
		this.state = state;
	}
}

function check(this c: Check, what: string, held: boolean): void {
	console.log(`${held ? "ok  " : "FAIL"} ${what}`);
	if (!held) { c.fails += 1; }
}

function server(this c: Check, args: string[]): Ran {
	return ran(c.bin, args);
}

function pidOf(this c: Check): string {
	return lineAfter(c.server(["status"]).out, "pid ");
}

function clientsOf(this c: Check): string {
	return lineAfter(c.server(["status"]).out, "attached clients ");
}

function proxy(this c: Check): ChildProcess {
	const started = spawn(c.bin, ["proxy", "--state-dir", c.state]);
	if (!started.ok) { throw new Error(`proxy: ${started.error.message}`); }
	const _sent = started.value.write(attachFrames(), 5000);
	return started.value;
}

when (macos) {
	@include("libproc.h");
	@include("dlfcn.h");

	extern function proc_pidinfo(pid: int32, flavor: int32, arg: uint64, buffer: Ptr<uint64>, size: int32): int32;
	extern function dlsym(handle: Ptr<void> | null, name: cstring): Ptr<void> | null;
	extern const RTLD_DEFAULT: Ptr<void> | null from "RTLD_DEFAULT";

	const PROC_PIDCOALITIONINFO: int32 = 20;

	function coalition(pid: string): uint64 {
		const info: uint64[] = [0, 0, 0, 0, 0];
		const read = proc_pidinfo(Number(pid) as int32, PROC_PIDCOALITIONINFO, 0, info as Span<uint64> as Ptr<uint64>, 40);
		return read == 40 ? info[0] : 0;
	}

	function responsible(pid: string): int32 {
		const symbol = dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid");
		if (symbol === null) { return -1; }
		return (symbol as CFunction<(pid: int32) => int32>)(Number(pid) as int32);
	}
}

function children(pid: string): string {
	return ran("pgrep", ["-P", pid]).out.trim();
}

function holderOf(socket: string): string {
	const base = socket.endsWith(".sock") ? socket.slice(0, socket.length - 5) : socket;
	return ran("pgrep", ["-f", `hold --socket ${base}.holder.`]).out.trim().split("\n")[0];
}

function proxies(bin: string): string {
	return ran("pgrep", ["-f", `${bin} proxy`]).out.trim();
}

async function main(): Promise<int32> {
	if (argv.length < 2) {
		console.error("usage: serverCheck <haro-server>");
		return 2;
	}
	const bin = argv[1];
	const work = `/tmp/haro-check-${Date.now()}`;
	if (!mkdirExclusive(work).ok) { console.error(`cannot make ${work}`); return 2; }
	const socket = `${work}/run/haro.sock`;
	env.set("HARO_SOCKET", socket);
	env.set("XDG_STATE_HOME", `${work}/xdg`);
	when (macos) { const _local = env.delete("SSH_CONNECTION"); }
	const c = new Check(bin, `${work}/state`);

	const version = c.server(["version"]);
	console.log(version.out.trim());
	c.check("version names protocol and vt", version.out.includes(" protocol ") && version.out.includes(" vt "));
	c.check("start detaches a server", exitOf(bin, ["start", "--state-dir", c.state]) == 0);
	c.check("a second start is refused", exitOf(bin, ["start", "--state-dir", c.state]) != 0);
	let first = c.pidOf();
	c.check("status names a pid", first != "");
	when (macos) {
		const said = readFile(`${c.state}/server.log`);
		const log = said.ok ? said.value : "";
		const denied = log.includes("launchctl bootstrap") &&
			["Operation not permitted", "Not privileged", "Permission denied"].some((e: string): boolean => log.includes(e));
		if (denied) {
			console.log(`skip launchd checks: bootstrap denied by this environment: ${log}`);
		} else {
			c.check("start went through a one-shot launchd job, not the direct fallback",
				said.ok && !log.includes("launchd startup failed"));
			c.check("the one-shot launchd job is gone once the server serves",
				!ran("/bin/launchctl", ["list"]).out.includes("dev.haro.server."));
			c.check("the server is no child of the launcher", ran("ps", ["-o", "ppid=", "-p", first]).out.trim() == "1");
			c.check("the server left the launcher's coalition",
				coalition(first) != 0 && coalition(first) != coalition(`${pid}`));
			c.check("the detached server is responsible for itself", responsible(first) == Number(first) as int32);
		}
	}

	const held = c.proxy();
	await sleepAsync(2000);
	const welcome = held.readBytes(ChildStream.Stdout, 5000);
	c.check("the proxy relays the server's Welcome first",
		welcome.ok && welcome.value.data.length > 4 && welcome.value.data[4] == (MessageKind.Welcome as uint8));
	c.check("the proxied client is attached", c.clientsOf() == "1");
	const _hup = ran("kill", ["-HUP", `${held.pid}`]);
	const _killed = held.kill();
	await sleepAsync(1000);
	c.check("the server outlives a hung-up, killed proxy", c.pidOf() == first);
	c.check("the killed proxy's client is gone", c.clientsOf() == "0");
	const holder = holderOf(socket);
	c.check("the server's shell runs in its holder and outlives the proxy", holder != "" && children(holder) != "");
	const handed = holder == "" ? "" : children(holder);
	when (macos) {
		const program = handed.split("\n")[0];
		c.check("holder and its programs share the server's coalition",
			coalition(holder) == coalition(first) && coalition(program) == coalition(first));
		c.check("the holder owns its responsibility", responsible(holder) == Number(holder) as int32);
		c.check("terminal programs do not disclaim: the holder answers for them", responsible(program) == Number(holder) as int32);
	}
	const typing = c.proxy();
	await sleepAsync(1500);
	const _reported = typing.write(frameOf({ kind: MessageKind.Input, pane: 1 as PaneId,
		bytes: [..."printf '\\033]7501;state=done:app=check\\007'\r".asBytes()] }), 5000);
	await sleepAsync(1500);
	const marker = `${work}/typed-behind-the-pause`;
	const restarting = spawn(bin, ["restart", "--state-dir", c.state]);
	const paused = await pauseSeen(typing);
	await sleepAsync(500);
	const _typed = typing.write(frameOf({ kind: MessageKind.Input, pane: 1 as PaneId, bytes: [...`touch ${marker}\r`.asBytes()] }) +
		frameOf({ kind: MessageKind.Paused }), 5000);
	const status = restarting.ok ? restarting.value.wait(30000) : null;
	const restartedCode = status !== null && status.ok ? status.value.code : -1;
	for (let waited = 0; waited < 30 && !exists(marker); waited++) { await sleepAsync(100); }
	c.check("a restart pauses an attached window, and what it types before answering reaches its shell",
		paused && exists(marker));
	const _typingKilled = typing.kill();
	const looking = c.proxy();
	c.check("a restart keeps a pane's agent status: a window attached after it sees the report", await statusSeen(looking));
	const _lookingKilled = looking.kill();
	const after = c.pidOf();
	c.check("a restart hands the shells over: the next server runs them, still in the same holder",
		restartedCode == 0 && after != "" && after != first && ran("kill", ["-0", first]).code != 0 &&
		holderOf(socket) == holder && handed != "" && children(holder) == handed);
	first = after;

	const ending = c.proxy();
	await sleepAsync(1000);
	ending.closeStdin();
	const endingOut = ending.readBytes(ChildStream.Stdout, 5000);
	const _ended = ending.wait(5000);
	c.check("a proxy whose stdin ends exits and leaves the server",
		c.pidOf() == first && endingOut.ok && endingOut.value.data.length > 0);

	const lingering = c.proxy();
	await sleepAsync(2000);
	c.check("stop through the protocol", c.server(["stop"]).code == 0);
	for (let waited = 0; waited < 50 && proxies(bin) != ""; waited++) { await sleepAsync(100); }
	c.check("a proxy ends when its server stops", proxies(bin) == "");
	c.check("no server answers after stop", c.server(["status"]).code != 0);
	for (let waited = 0; waited < 50 && holderOf(socket) != ""; waited++) { await sleepAsync(100); }
	c.check("the stopped server's holder and shells are gone",
		holderOf(socket) == "" && children(holder) == "" && ran("kill", ["-0", first]).code != 0);
	const _lingering = lingering.kill();

	const starting = c.proxy();
	const startingOut = starting.readBytes(ChildStream.Stdout, 10000);
	starting.closeStdin();
	const _started = starting.wait(5000);
	const second = c.pidOf();
	c.check("a proxy starts a server when none answers",
		second != "" && second != first && startingOut.ok && startingOut.value.data.length > 0);
	c.check("logs prints the detached log", c.server(["logs", "--state-dir", c.state]).out.includes("serving"));
	const keeper = holderOf(socket);
	const shells = keeper == "" ? "" : children(keeper);
	const _killed9 = ran("kill", ["-9", second]);
	await sleepAsync(300);
	c.check("a server killed with -9 leaves its holder and shells running",
		shells != "" && ran("kill", ["-0", keeper]).code == 0 && children(keeper) == shells);
	for (const pid of shells.split("\n")) { const _k = ran("kill", ["-9", pid]); }
	if (keeper != "") { const _k = ran("kill", ["-9", keeper]); }
	if (c.fails > 0) {
		for (const path of [`${c.state}/server.log`, `${work}/xdg/haro/server.log`]) {
			const log = readFile(path);
			console.log(`${path} ends:\n${log.ok ? log.value.split("\n").slice(-30).join("\n") : "(unreadable)"}`);
		}
		console.log(ran("/bin/sh", ["-c", `lsof ${work}/xdg/haro/*.lock; ps -axo pid,ppid,command | grep -e 'haro-server' -e hold | grep -v grep`]).out);
		console.log(`server check: kept ${work}`);
	} else {
		const _gone = removeAll(work);
	}
	console.log(`server check: ${c.fails} failed`);
	return c.fails == 0 ? 0 : 1;
}

exit(await main());
