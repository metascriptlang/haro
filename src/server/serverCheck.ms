import { argv, env, exit, pid } from "std/process";
import {
	ChildProcess,
	ChildStream,
	ProcessErrorKind,
	spawn,
} from "std/process";
import { exists, mkdirExclusive, readFile, removeAll } from "std/fs";
import { sleepAsync } from "std/core/promise";
import { PaneId } from "../workspace/tree";
import { PaneContext } from "../workspace/paneContext";
import { ProgramReport } from "../vt/programStatus";
import {
	Decoder,
	Message,
	MessageKind,
	PROTOCOL_VERSION,
	Role,
	encode,
	push,
} from "./protocol";
import { coreLockPath } from "./statePaths";
import { closeLockFile, openLockFile, tryLock } from "../process/fileLock";
import { tmpDir } from "std/os";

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
	return (
		frameOf({
			kind: MessageKind.Hello,
			version: PROTOCOL_VERSION,
			role: Role.Window,
			cols: 80,
			rows: 24,
			vtBuild: "",
		}) + frameOf({ kind: MessageKind.Attach })
	);
}

async function heard(
	window: ChildProcess,
	wanted: (m: Message) => boolean,
	d: Decoder = Decoder.create(),
): Promise<boolean> {
	const deadline = Date.now() + 10000;
	while (Date.now() < deadline) {
		const got = window.readBytes(ChildStream.Stdout, 1000);
		if (!got.ok) {
			if (got.error.kind == ProcessErrorKind.Timeout) { continue; }
			return false;
		}
		if (got.value.ended) { return false; }
		const messages = d.push([...got.value.data]);
		if (!messages.ok) { return false; }
		if (messages.value.some(wanted)) { return true; }
	}
	return false;
}

async function pauseSeen(
	window: ChildProcess,
	d: Decoder,
): Promise<boolean> {
	return await heard(
		window,
		(m: Message): boolean => m.kind == MessageKind.Pause,
		d,
	);
}

function reportsCheck(c: PaneContext): boolean {
	return c.pane == (1 as PaneId) &&
		c.programs.some((r: ProgramReport): boolean => r.app == "check");
}

async function statusSeen(
	window: ChildProcess,
	d: Decoder = Decoder.create(),
): Promise<boolean> {
	return await heard(
		window,
		(m: Message): boolean =>
			m.kind == MessageKind.Layout && m.contexts.some(reportsCheck),
		d,
	);
}

async function resumesSeen(
	window: ChildProcess,
	program: string,
): Promise<boolean> {
	return await heard(
		window,
		(m: Message): boolean =>
			m.kind == MessageKind.Layout && m.contexts.some(
				(p: PaneContext): boolean =>
					p.pane == (1 as PaneId) && p.resumes == program,
			),
	);
}

function exitOf(program: string, args: string[]): int64 {
	const started = spawn(program, args);
	if (!started.ok) { return -1; }
	const status = started.value.wait(30000);
	return status.ok ? status.value.code : -1;
}

class Check {
	readonly bin: string;
	readonly work: string;
	readonly state: string;
	readonly socket: string;
	fails: int32 = 0;

	constructor(bin: string, work: string) {
		this.bin = bin;
		this.work = work;
		this.state = `${work}/state`;
		this.socket = `${work}/run/haro.sock`;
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

async function clientsBecome(this c: Check, count: string): Promise<boolean> {
	return await becomes((): boolean => c.clientsOf() == count);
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

	extern function proc_pidinfo(
		pid: int32,
		flavor: int32,
		arg: uint64,
		buffer: Ptr<uint64>,
		size: int32,
	): int32;
	extern function dlsym(
		handle: Ptr<void> | null,
		name: cstring,
	): Ptr<void> | null;
	extern const RTLD_DEFAULT: Ptr<void> | null from "RTLD_DEFAULT";

	const PROC_PIDCOALITIONINFO: int32 = 20;

	function coalition(pid: string): uint64 {
		const info: uint64[] = [0, 0, 0, 0, 0];
		const read = proc_pidinfo(
			Number(pid) as int32,
			PROC_PIDCOALITIONINFO,
			0,
			info as Span<uint64> as Ptr<uint64>,
			40,
		);
		return read == 40 ? info[0] : 0;
	}

	function responsible(pid: string): int32 {
		const symbol = dlsym(
			RTLD_DEFAULT,
			"responsibility_get_pid_responsible_for_pid",
		);
		if (symbol === null) { return -1; }
		return (symbol as CFunction<(pid: int32) => int32>)(Number(pid) as int32);
	}
}

async function becomes(held: () => boolean): Promise<boolean> {
	const deadline = Date.now() + 15000;
	while (!held()) {
		if (Date.now() > deadline) { return false; }
		await sleepAsync(100);
	}
	return true;
}

function has(pids: string, wanted: string): boolean {
	const running = pids.split("\n");
	return wanted != "" &&
		wanted.split("\n").every((pid: string): boolean => running.includes(pid));
}

function withoutSock(socket: string): string {
	return socket.endsWith(".sock")
		? socket.slice(0, socket.length - 5)
		: socket;
}

when (windows) {
	function processesWhere(condition: string): string {
		const query = "Get-CimInstance Win32_Process | " +
			`Where-Object { $_.ProcessId -ne $PID -and ${condition} } | ` +
			"ForEach-Object { $_.ProcessId }";
		return ran("powershell", ["-NoProfile", "-Command", query])
			.out.replaceAll("\r", "").trim();
	}

	function alive(pid: string): boolean {
		return pid != "" && processesWhere(`$_.ProcessId -eq ${pid}`) != "";
	}

	function children(pid: string): string {
		const hosts = "@('conhost.exe', 'OpenConsole.exe')";
		return pid == "" ? "" : processesWhere(
			`$_.ParentProcessId -eq ${pid} -and $_.Name -notin ${hosts}`,
		);
	}

	function runningWith(words: string): string {
		return processesWhere(
			`$_.CommandLine -and $_.CommandLine.Contains('${words}')`,
		);
	}

	function holders(socket: string): string {
		return runningWith(`hold --socket ${withoutSock(socket)}.holder.`);
	}

	function proxies(c: Check): string {
		return runningWith(`proxy --state-dir ${c.state}`);
	}

	function killed(pid: string): void {
		const _killed = ran("taskkill", ["/F", "/PID", pid]);
	}

	const REPORT_DONE = "powershell -NoProfile -Command \"[Console]::Write(" +
		"[char]27 + ']7501;state=done:app=check' + [char]7)\"\r";

	function made(file: string): string {
		return `type nul > "${file.replaceAll("/", "\\")}"\r`;
	}
} else {
	function alive(pid: string): boolean {
		return ran("kill", ["-0", pid]).code == 0;
	}

	function children(pid: string): string {
		return ran("pgrep", ["-P", pid]).out.trim();
	}

	function holders(socket: string): string {
		const words = `hold --socket ${withoutSock(socket)}.holder.`;
		return ran("pgrep", ["-f", words]).out.trim();
	}

	function proxies(c: Check): string {
		return ran("pgrep", ["-f", `${c.bin} proxy`]).out.trim();
	}

	function killed(pid: string): void {
		const _killed = ran("kill", ["-9", pid]);
	}

	const REPORT_DONE = "printf '\\033]7501;state=done:app=check\\007'\r";

	function made(file: string): string {
		return `touch ${file}\r`;
	}
}

function checkStart(c: Check): string {
	const version = c.server(["version"]);
	console.log(version.out.trim());
	c.check(
		"version names protocol and vt",
		version.out.includes(" protocol ") && version.out.includes(" vt "),
	);
	const start = ["start", "--state-dir", c.state];
	c.check("start detaches a server", exitOf(c.bin, start) == 0);
	c.check("a second start is refused", exitOf(c.bin, start) != 0);
	const first = c.pidOf();
	c.check("status names a pid", first != "");
	return first;
}

when (macos) {
	function checkLaunchd(c: Check, first: string): void {
		const said = readFile(`${c.state}/server.log`);
		const log = said.ok ? said.value : "";
		const denials = [
			"Operation not permitted",
			"Not privileged",
			"Permission denied",
		];
		const denied = log.includes("launchctl bootstrap") &&
			denials.some((e: string): boolean => log.includes(e));
		if (denied) {
			console.log(
				"skip launchd checks: " +
					`bootstrap denied by this environment: ${log}`,
			);
			return;
		}
		c.check(
			"start went through a one-shot launchd job, not the direct fallback",
			said.ok && !log.includes("launchd startup failed"),
		);
		const jobs = ran("/bin/launchctl", ["list"]).out;
		c.check(
			"the one-shot launchd job is gone once the server serves",
			!jobs.includes("dev.haro.server."),
		);
		const parent = ran("ps", ["-o", "ppid=", "-p", first]).out.trim();
		c.check("the server is no child of the launcher", parent == "1");
		c.check(
			"the server left the launcher's coalition",
			coalition(first) != 0 && coalition(first) != coalition(`${pid}`),
		);
		c.check(
			"the detached server is responsible for itself",
			responsible(first) == Number(first) as int32,
		);
	}

	function checkResponsibility(
		c: Check,
		first: string,
		holder: string,
		program: string,
	): void {
		c.check(
			"holder and its programs share the server's coalition",
			coalition(holder) == coalition(first) &&
				coalition(program) == coalition(first),
		);
		c.check(
			"the holder owns its responsibility",
			responsible(holder) == Number(holder) as int32,
		);
		c.check(
			"terminal programs do not disclaim: the holder answers for them",
			responsible(program) == Number(holder) as int32,
		);
	}
}

async function checkProxy(c: Check, first: string): Promise<void> {
	const held = c.proxy();
	const welcome = held.readBytes(ChildStream.Stdout, 10000);
	c.check(
		"the proxy relays the server's Welcome first",
		welcome.ok && welcome.value.data.length > 4 &&
			welcome.value.data[4] == (MessageKind.Welcome as uint8),
	);
	c.check("the proxied client is attached", await c.clientsBecome("1"));
	when (!windows) { const _hup = ran("kill", ["-HUP", `${held.pid}`]); }
	const _killed = held.kill();
	c.check("the killed proxy's client is gone", await c.clientsBecome("0"));
	c.check(
		"the server outlives a hung-up, killed proxy",
		c.pidOf() == first,
	);
}

function inputFrame(text: string): string {
	return frameOf({
		kind: MessageKind.Input,
		pane: 1 as PaneId,
		bytes: [...text.asBytes()],
	});
}

async function checkRestart(
	c: Check,
	first: string,
	holder: string,
	handed: string,
): Promise<string> {
	const typing = c.proxy();
	const heardByTyping = Decoder.create();
	const _attached = await c.clientsBecome("1");
	const _reported = typing.write(inputFrame(REPORT_DONE), 5000);
	c.check(
		"a window hears the agent status its pane reports",
		await statusSeen(typing, heardByTyping),
	);
	const marker = `${c.work}/typed-behind-the-pause`;
	const restarting = spawn(c.bin, ["restart", "--state-dir", c.state]);
	const paused = await pauseSeen(typing, heardByTyping);
	await sleepAsync(500);
	const _typed = typing.write(
		inputFrame(made(marker)) + frameOf({ kind: MessageKind.Paused }),
		5000,
	);
	const status = restarting.ok ? restarting.value.wait(30000) : null;
	const code = status !== null && status.ok ? status.value.code : -1;
	for (let waited = 0; waited < 30 && !exists(marker); waited++) {
		await sleepAsync(100);
	}
	c.check(
		"a restart pauses an attached window, " +
			"and what it types before answering reaches its shell",
		paused && exists(marker),
	);
	const _typingKilled = typing.kill();
	const looking = c.proxy();
	c.check(
		"a restart keeps a pane's agent status: " +
			"a window attached after it sees the report",
		await statusSeen(looking),
	);
	const _lookingKilled = looking.kill();
	const after = c.pidOf();
	c.check(
		"a restart hands the shells over: " +
			"the next server runs them, still in the same holder",
		code == 0 && after != "" && after != first && !alive(first) &&
			holders(c.socket) == holder && has(children(holder), handed),
	);
	return after;
}

function hooked(c: Check, json: string): int64 {
	const started = spawn(c.bin, ["agent", "claude", "--hook", "--pane", "1"]);
	if (!started.ok) { return -1; }
	const child = started.value;
	const _sent = child.write(json, 5000);
	child.closeStdin();
	const status = child.wait(30000);
	return status.ok ? status.value.code : -1;
}

async function checkResume(c: Check): Promise<void> {
	const began = `{"session_id":"a1-b2","hook_event_name":"SessionStart"}`;
	const ran = hooked(c, began);
	const told = c.proxy();
	c.check(
		"an agent's session hook records the command that opens it again",
		ran == 0 && await resumesSeen(told, "claude"),
	);
	const _toldKilled = told.kill();
	const left =
		`{"session_id":"a1-b2","hook_event_name":"SessionEnd","reason":"logout"}`;
	const forgot = hooked(c, left);
	const after = c.proxy();
	c.check(
		"an agent the person ended is not opened again",
		forgot == 0 && await resumesSeen(after, ""),
	);
	const _afterKilled = after.kill();
	const unknown = c.server(["agent", "vim", "--pane", "1"]);
	c.check(
		"an agent with no script is refused by name",
		unknown.code == 2 && unknown.out.includes("vim is not an agent"),
	);
}

async function checkStop(
	c: Check,
	first: string,
	holder: string,
): Promise<void> {
	const ending = c.proxy();
	await sleepAsync(1000);
	ending.closeStdin();
	const endingOut = ending.readBytes(ChildStream.Stdout, 5000);
	const _ended = ending.wait(5000);
	c.check(
		"a proxy whose stdin ends exits and leaves the server",
		c.pidOf() == first && endingOut.ok && endingOut.value.data.length > 0,
	);

	const lingering = c.proxy();
	await sleepAsync(2000);
	c.check("stop through the protocol", c.server(["stop"]).code == 0);
	for (let waited = 0; waited < 50 && proxies(c) != ""; waited++) {
		await sleepAsync(100);
	}
	c.check("a proxy ends when its server stops", proxies(c) == "");
	c.check("no server answers after stop", c.server(["status"]).code != 0);
	c.check(
		"the stopped server's holder and shells are gone",
		await becomes((): boolean => holders(c.socket) == "") &&
			children(holder) == "" && !alive(first),
	);
	const _lingering = lingering.kill();
}

function serverLog(c: Check): string {
	const said = readFile(`${c.state}/server.log`);
	return said.ok ? said.value : "";
}

const HELD = "is held by another server";

when (macos) {
	async function checkLosingStarter(c: Check): Promise<void> {
		const logged = (): string => {
			const said = readFile(`${c.work}/xdg/haro/server.log`);
			return said.ok ? said.value : "";
		};
		const seen = logged().length;
		const lost = c.server(["run", "--detach"]);
		let log = logged().slice(seen);
		for (let waited = 0; waited < 50 && !log.includes(HELD); waited++) {
			await sleepAsync(100);
			log = logged().slice(seen);
		}
		c.check(
			"a server started beside a running one leaves " +
				"without the direct fallback",
			lost.code == 0 && log.includes(HELD) &&
				!log.includes("launchd startup failed"),
		);
	}
}

async function checkWaitingStarter(c: Check): Promise<void> {
	const fd = openLockFile(coreLockPath(c.socket));
	if (fd === null || !tryLock(fd).ok) {
		c.check("the stopped server let go of its lock", false);
		return;
	}
	const seen = serverLog(c).length;
	const starting = spawn(c.bin, ["start", "--state-dir", c.state]);
	await sleepAsync(3000);
	const early = serverLog(c).slice(seen);
	closeLockFile(fd);
	const status = starting.ok ? starting.value.wait(30000) : null;
	c.check(
		"a start waits for the server that holds the lock, " +
			"and starts one only once it is gone",
		early == "" && status !== null && status.ok &&
			status.value.code == 0 && c.pidOf() != "",
	);
	const _stopped = c.server(["stop"]);
	const _gone = await becomes((): boolean => holders(c.socket) == "");
}

async function checkCrash(c: Check, stopped: string): Promise<void> {
	const starting = c.proxy();
	const startingOut = starting.readBytes(ChildStream.Stdout, 10000);
	starting.closeStdin();
	const _started = starting.wait(5000);
	const second = c.pidOf();
	c.check(
		"a proxy starts a server when none answers",
		second != "" && second != stopped && startingOut.ok &&
			startingOut.value.data.length > 0,
	);
	const logs = c.server(["logs", "--state-dir", c.state]).out;
	c.check("logs prints the detached log", logs.includes("serving"));
	const keeper = holders(c.socket);
	const shells = keeper == "" ? "" : children(keeper);
	killed(second);
	c.check(
		"a server killed with -9 leaves its holder and shells running",
		!alive(second) && has(children(keeper), shells),
	);
	const back = await becomes((): boolean => {
		const now = c.pidOf();
		return now != "" && now != second;
	});
	c.check(
		"the holder starts a server again, which takes the shells back",
		back && holders(c.socket) == keeper && has(children(keeper), shells),
	);
	const _stopped = c.server(["stop"]);
	c.check(
		"a stop then ends the shells a crash left",
		await becomes((): boolean => holders(c.socket) == ""),
	);
}

function endLeftovers(c: Check): void {
	for (const holder of holders(c.socket).split("\n")) {
		if (holder == "") { continue; }
		const shells = children(holder);
		killed(holder);
		for (const shell of shells.split("\n")) {
			if (shell != "") { killed(shell); }
		}
	}
	const left = c.pidOf();
	if (left != "") { killed(left); }
}

function printLeftovers(c: Check): void {
	const logs = [`${c.state}/server.log`, `${c.work}/xdg/haro/server.log`];
	for (const path of logs) {
		const log = readFile(path);
		const tail = log.ok
			? log.value.split("\n").slice(-30).join("\n")
			: "(unreadable)";
		console.log(`${path} ends:\n${tail}`);
	}
	when (windows) {
		console.log(`still running: ${runningWith("hold --socket")}`);
	} else {
		const running = `lsof ${c.work}/xdg/haro/*.lock; ps -axo pid,ppid,command ` +
			"| grep -e 'haro-server' -e hold | grep -v grep";
		console.log(ran("/bin/sh", ["-c", running]).out);
	}
	console.log(`server check: kept ${c.work}`);
}

function checkRoot(): string {
	when (windows) {
		return tmpDir().replaceAll("\\", "/");
	} else {
		return "/tmp";
	}
}

async function main(): Promise<int32> {
	if (argv.length < 2) {
		console.error("usage: serverCheck <haro-server>");
		return 2;
	}
	const work = `${checkRoot()}/haro-check-${Date.now()}`;
	if (!mkdirExclusive(work).ok) {
		console.error(`cannot make ${work}`);
		return 2;
	}
	const c = new Check(argv[1], work);
	env.set("HARO_SOCKET", c.socket);
	env.set("XDG_STATE_HOME", `${work}/xdg`);
	when (windows) {
		env.set("USERPROFILE", `${work}/home`);
	} else {
		env.set("SHELL", "/bin/sh");
	}
	when (macos) { const _local = env.delete("SSH_CONNECTION"); }

	const first = checkStart(c);
	when (macos) { checkLaunchd(c, first); }
	await checkProxy(c, first);
	const holder = holders(c.socket);
	const handed = holder == "" ? "" : children(holder);
	c.check(
		"the server's shell runs in its holder and outlives the proxy",
		handed != "",
	);
	when (macos) {
		checkResponsibility(c, first, holder, handed.split("\n")[0]);
	}
	const next = await checkRestart(c, first, holder, handed);
	await checkResume(c);
	when (macos) { await checkLosingStarter(c); }
	await checkStop(c, next, holder);
	await checkWaitingStarter(c);
	await checkCrash(c, next);
	if (c.fails > 0) {
		printLeftovers(c);
		endLeftovers(c);
	} else {
		const _gone = removeAll(work);
	}
	console.log(`server check: ${c.fails} failed`);
	return c.fails == 0 ? 0 : 1;
}

exit(await main());
