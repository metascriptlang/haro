import { randomOctets } from "std/crypto/pure/random";
import { appendFile, chmod, isDir, mkdirExclusive, readDirNames, realpath, removeAll, remove, writeFileExclusive } from "std/fs";
import { join } from "std/fs/path";
import { ChildStream, cwd, env, envPairs, execPath, spawn as spawnProcess } from "std/process";
import { sleepAsync } from "std/core/promise";
import { append } from "../pty/bytes";
import { Connection, connectToUnix, listenUnix } from "./transport";

export const SENTINEL = "--haro-launchd";
export const DETACH_ENV = "HARO_LAUNCHD_DETACH";
export const RESPONSIBLE_ENV = "_HARO_RESPONSIBLE_PID";
const LAUNCHCTL = "/bin/launchctl";
const PREFIX = "dev.haro.server.";
const DIR_PREFIX = "haro-launchd-";
const HANDSHAKE_MS: int32 = 10000;
const POLL_MS: int32 = 10;
const STALE_MS: number = 60000;
const DIR_ID_OCTETS: int32 = 16;
const GUI_CHECK_MS: int32 = 1000;
const ACCESSORY_POLICY: int64 = 1;
const AUDIT_GRAPHIC_FLAG: uint32 = 0x10;
const STAT_WORDS: int32 = 36;
const STAT_UID_WORD: int32 = 4;
export const DIRECT_ENV = "HARO_LAUNCHD_DIRECT";
const BUNDLE_TAIL = "/Haro Server.app/Contents/MacOS/haro-server";

export struct Limit {
	resource: int32;
	soft: uint64;
	hard: uint64;
}

export struct Inherited {
	args: string[];
	env: string[];
	limits: Limit[];
}

export function hexOf(octets: Readonly<Span<uint8>>): string {
	const digits = "0123456789abcdef";
	let out = "";
	for (const b of octets) {
		out += digits[(b >> 4) as int32];
		out += digits[(b & 0xf) as int32];
	}
	return out;
}

export function xml(value: string): Result<string, string> {
	if (value.includes("\uFFFE") || value.includes("\uFFFF")) {
		return Result.err("a launchd value holds an XML noncharacter");
	}
	for (const c of value) {
		if (c.charCodeAt(0) < 0x20 && c != "\t" && c != "\n") {
			return Result.err("a launchd value holds an XML control character");
		}
	}
	return Result.ok(value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;").replaceAll("\"", "&quot;"));
}

export function plist(exe: string, dir: string, log: string, label: string, socket: string, mask: int32): Result<string, string> {
	const pair = (key: string, value: string): Result<string, string> => {
		const escaped = try xml(value);
		return Result.ok(`<key>${key}</key><string>${escaped}</string>`);
	};
	let out = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict>";
	out += try pair("Label", label);
	out += `<key>ProgramArguments</key><array><string>${try xml(exe)}</string><string>${SENTINEL}</string></array>`;
	out += `<key>EnvironmentVariables</key><dict>${try pair(DETACH_ENV, socket)}</dict>`;
	out += try pair("WorkingDirectory", dir);
	out += try pair("StandardInPath", "/dev/null");
	out += try pair("StandardOutPath", "/dev/null");
	out += try pair("StandardErrorPath", log);
	out += try pair("ProcessType", "Interactive");
	out += `<key>RunAtLoad</key><false/><key>KeepAlive</key><false/><key>AbandonProcessGroup</key><true/><key>Umask</key><integer>${mask}</integer></dict></plist>`;
	return Result.ok(out);
}

// `launchctl list` rows are `<pid|-> <status> <label>`; a job of ours with no pid that is a minute old
// has finished its one run and was left behind by a launcher that died before removing it.
export function staleLabels(list: string, nowMs: number): string[] {
	const out: string[] = [];
	for (const line of list.split("\n")) {
		const fields = line.replaceAll("\t", " ").split(" ").filter((f: string): boolean => f != "");
		if (fields.length < 3 || fields[0] != "-") { continue; }
		const label = fields[2];
		if (!label.startsWith(PREFIX)) { continue; }
		const dot = label.lastIndexOf(".");
		const stamp = Number(label.slice(dot + 1));
		if (dot < PREFIX.length || Number.isNaN(stamp)) { continue; }
		if (nowMs - stamp >= STALE_MS) { out.push(label); }
	}
	return out;
}

export function jobState(output: string): string {
	const keys = ["state =", "pid =", "runs =", "last exit code =", "last terminating signal ="];
	const fields: string[] = [];
	for (const line of output.split("\n")) {
		if (!line.startsWith("\t") || line.startsWith("\t\t")) { continue; }
		const trimmed = line.trim();
		if (keys.some((k: string): boolean => trimmed.startsWith(k))) { fields.push(trimmed); }
	}
	return fields.length == 0 ? "no spawn state reported" : fields.join("; ");
}

export function framed(payload: Readonly<Span<uint8>>): uint8[] {
	const n = payload.length as uint32;
	const out: uint8[] = [
		(n & 0xff) as uint8, ((n >> 8) & 0xff) as uint8, ((n >> 16) & 0xff) as uint8, ((n >> 24) & 0xff) as uint8,
	];
	out.append(payload);
	return out;
}

export function unframed(bytes: uint8[]): uint8[] | null {
	if (bytes.length < 4) { return null; }
	const n = (bytes[0] as int32) | ((bytes[1] as int32) << 8) | ((bytes[2] as int32) << 16) | ((bytes[3] as int32) << 24);
	if (bytes.length < 4 + n) { return null; }
	return bytes.slice(4, 4 + n);
}

when (macos) {
	@include("./macDetach.h");
	@compile("./macDetach.c");
	@include("unistd.h");
	@include("signal.h");
	@include("errno.h");
	@include("sys/stat.h");
	@include("sys/resource.h");
	@include("dlfcn.h");
	@include("bsm/audit.h");

	extern function haroExecDisclaimed(args: Readonly<Span<uint8>>): int32;
	extern function haroDetachExec(args: Readonly<Span<uint8>>): int32;
	extern function getuid(): uint32;
	extern function getpid(): int32;
	extern function getppid(): int32;
	extern function umask(mask: uint16): uint16;
	extern function getrlimit(resource: int32, limit: Ptr<void>): int32;
	extern function setrlimit(resource: int32, limit: Ptr<void>): int32;
	extern function killPid(pid: int32, sig: int32): int32 from "kill";
	extern function lstat(path: cstring, buf: Ptr<void>): int32;
	extern const S_IFMT: uint32 from "S_IFMT";
	extern const S_IFDIR: uint32 from "S_IFDIR";
	extern function getaudit_addr(info: Ptr<void>, size: int32): int32;
	extern function dlopen(path: cstring, mode: int32): Ptr<void> | null;
	extern function dlsym(handle: Ptr<void>, name: cstring): Ptr<void> | null;
	extern const errno: int32 from "errno";
	extern const EINVAL: int32 from "EINVAL";
	extern const ESRCH: int32 from "ESRCH";
	extern const RTLD_LAZY: int32 from "RTLD_LAZY";
	extern const RTLD_GLOBAL: int32 from "RTLD_GLOBAL";

	type ObjcClass = CFunction<(name: cstring) => Ptr<void> | null>;
	type ObjcSelector = CFunction<(name: cstring) => Ptr<void> | null>;
	type ObjcSend = CFunction<(target: Ptr<void> | null, selector: Ptr<void> | null) => Ptr<void> | null>;
	type ObjcSendLong = CFunction<(target: Ptr<void> | null, selector: Ptr<void> | null, value: int64) => int8>;

	function argBlock(args: string[]): Vec<uint8> {
		let block: Vec<uint8> = [];
		for (const a of args) { block = [...block, ...a.asBytes(), 0]; }
		return block;
	}

	function bySsh(): boolean {
		return env.get("SSH_CONNECTION") != "";
	}

	function capture(args: string[]): Result<Inherited, string> {
		const pairs = envPairs();
		pairs.delete(DETACH_ENV);
		pairs.delete(DIRECT_ENV);
		pairs.delete("XPC_FLAGS");
		pairs.set("XPC_SERVICE_NAME", "0");
		const vars: string[] = [];
		for (const [k, v] of pairs) { vars.push(`${k}=${v}`); }
		const limits: Limit[] = [];
		for (let resource: int32 = 0; ; resource++) {
			const slot: uint64[] = [0, 0];
			if (getrlimit(resource, slot as Span<uint64> as Ptr<void>) != 0) {
				if (errno == EINVAL) { break; }
				return Result.err(`getrlimit ${resource} failed (errno ${errno})`);
			}
			limits.push({ resource: resource, soft: slot[0], hard: slot[1] });
		}
		return Result.ok({ args: args, env: vars, limits: limits });
	}

	function restore(inherited: Inherited): Result<void, string> {
		for (const l of inherited.limits) {
			const current: uint64[] = [0, 0];
			if (getrlimit(l.resource, current as Span<uint64> as Ptr<void>) != 0) {
				return Result.err(`getrlimit ${l.resource} failed (errno ${errno})`);
			}
			if (current[0] == l.soft && current[1] == l.hard) { continue; }
			const wanted: uint64[] = [l.soft, l.hard];
			if (setrlimit(l.resource, wanted as Span<uint64> as Ptr<void>) != 0) {
				return Result.err(`cannot restore resource limit ${l.resource} (errno ${errno})`);
			}
			const _read = getrlimit(l.resource, current as Span<uint64> as Ptr<void>);
			if (current[0] != l.soft || current[1] != l.hard) {
				return Result.err(`resource limit ${l.resource} was clamped instead of inherited`);
			}
		}
		for (const [k, _v] of envPairs()) { const _gone = env.delete(k); }
		for (const entry of inherited.env) {
			const eq = entry.indexOf("=", 1);
			if (eq > 0) { const _set = env.set(entry.slice(0, eq), entry.slice(eq + 1)); }
		}
		return Result.ok(undefined);
	}

	async function launchctlWithin(args: string[], ms: int32): Promise<Result<string, string>> {
		const started = spawnProcess(LAUNCHCTL, args, { mergeStderr: true });
		if (!started.ok) { return Result.err(`${LAUNCHCTL} ${args[0]}: ${started.error.message}`); }
		const child = started.value;
		let said = "";
		const deadline = Date.now() + ms;
		while (true) {
			const chunk = child.read(ChildStream.Stdout, POLL_MS);
			if (chunk.ok) { said += chunk.value.data; }
			const status = child.wait(0);
			if (status.ok) {
				const rest = child.read(ChildStream.Stdout, 0);
				if (rest.ok) { said += rest.value.data; }
				child.close();
				if (status.value.code == 0) { return Result.ok(said); }
				return Result.err(`launchctl ${args[0]}: ${said.trim()} (exit ${status.value.code})`);
			}
			if (Date.now() >= deadline) {
				const _killed = child.kill();
				child.close();
				return Result.err(`launchctl ${args[0]} exceeded its deadline`);
			}
			await sleepAsync(POLL_MS);
		}
	}

	async function removeStale(domain: string, nowMs: number, log: (line: string) => void): Promise<void> {
		const list = await launchctlWithin(["list"], HANDSHAKE_MS);
		if (!list.ok) { return; }
		for (const label of staleLabels(list.value, nowMs)) {
			const gone = await launchctlWithin(["bootout", `${domain}/${label}`], HANDSHAKE_MS);
			if (!gone.ok) { log(`haro server: cannot remove finished launchd job ${domain}/${label}: ${gone.error}`); }
		}
	}

	function ownedDirectory(path: string): boolean {
		const st: uint32[] = [];
		for (let i: int32 = 0; i < STAT_WORDS; i++) { st.push(0); }
		if (lstat(path, st as Span<uint32> as Ptr<void>) != 0) { return false; }
		const mode = st[2] & 0xffff;
		return (mode & S_IFMT) == S_IFDIR && st[STAT_UID_WORD] == getuid();
	}

	function removeStaleDirs(root: string, nowMs: number, log: (line: string) => void): void {
		const names = readDirNames(root);
		if (!names.ok) { return; }
		for (const name of names.value) {
			if (!name.startsWith(DIR_PREFIX)) { continue; }
			const fields = name.slice(DIR_PREFIX.length).split("-");
			if (fields.length != 3 || fields[2].length != DIR_ID_OCTETS * 2) { continue; }
			const pid = Number(fields[0]);
			const stamp = Number(fields[1]);
			if (Number.isNaN(pid) || pid <= 0 || Number.isNaN(stamp) || nowMs - stamp < STALE_MS) { continue; }
			if (killPid(pid as int32, 0) == 0 || errno != ESRCH) { continue; }
			const path = join(root, name);
			if (!ownedDirectory(path)) { continue; }
			if (!removeAll(path).ok) { log(`haro server: cannot remove abandoned launchd directory ${path}`); }
		}
	}

	class Handshake {
		conn: Connection | null = null;
		got: uint8[] = [];
		closed: boolean = false;
	}

	// Starts `exe <args>` through a one-shot launchd job, so the server leaves the launching app's
	// process coalition, which macOS ends when that app quits; holders it starts inherit its coalition.
	export async function launchThroughLaunchd(exe: string, args: string[], log: string, say: (line: string) => void): Promise<Result<void, string>> {
		const inherited = try capture(args);
		const nowMs = Date.now();
		const domain = `gui/${getuid()}`;
		await removeStale(domain, nowMs, say);
		removeStaleDirs("/tmp", nowMs, say);
		const dir = `/tmp/${DIR_PREFIX}${getpid()}-${nowMs}-${hexOf(randomOctets(DIR_ID_OCTETS))}`;
		if (!mkdirExclusive(dir).ok || !chmod(dir, 0o700).ok) { return Result.err(`cannot create ${dir}`); }
		const label = `${PREFIX}${getpid()}.${nowMs}`;
		const target = `${domain}/${label}`;
		const shake = new Handshake();
		const socket = join(dir, "ready");
		const listened = listenUnix(socket, {
			accepted: (c: Connection): void => {
				if (shake.conn !== null) { c.close(); return; }
				shake.conn = c;
				c.start(
					(chunk: uint8[]): void => { shake.got.append(chunk); },
					(_reason): void => { shake.closed = true; },
				);
			},
			failed: (): void => {},
		});
		if (!listened.ok) {
			const _gone = removeAll(dir);
			return Result.err(`cannot listen at ${socket}`);
		}
		const listener = listened.value;
		let loaded = false;
		const finish = async (outcome: Result<void, string>): Promise<Result<void, string>> => {
			listener.close();
			if (loaded) { const _out = await launchctlWithin(["bootout", target], HANDSHAKE_MS); }
			const _gone = removeAll(dir);
			return outcome;
		};
		const mask = umask(0o077);
		const _restored = umask(mask);
		if (!appendFile(log, "").ok) { return await finish(Result.err(`cannot open ${log}`)); }
		const contents = plist(exe, cwd(), log, label, socket, mask as int32);
		if (!contents.ok) { return await finish(Result.err(contents.error)); }
		const file = join(dir, "job.plist");
		if (!writeFileExclusive(file, contents.value).ok || !chmod(file, 0o600).ok) {
			return await finish(Result.err(`cannot write ${file}`));
		}
		const booted = await launchctlWithin(["bootstrap", domain, file], HANDSHAKE_MS);
		const _plistGone = remove(file);
		if (!booted.ok) {
			const _partial = await launchctlWithin(["bootout", target], HANDSHAKE_MS);
			return await finish(Result.err(booted.error));
		}
		loaded = true;
		const failure = async (phase: string, error: string): Promise<Result<void, string>> => {
			const printed = await launchctlWithin(["print", target], GUI_CHECK_MS);
			const state = printed.ok ? jobState(printed.value) : `job state unavailable: ${printed.error}`;
			return await finish(Result.err(`${target}: ${phase}: ${error}; ${state}`));
		};
		const kicked = await launchctlWithin(["kickstart", target], HANDSHAKE_MS);
		if (!kicked.ok) { return await failure("kickstart", kicked.error); }
		const deadline = Date.now() + HANDSHAKE_MS;
		while (shake.conn === null) {
			if (Date.now() >= deadline) {
				return await failure("waiting for detach connection", "no detach connection within 10 s (the target may be an older binary)");
			}
			await sleepAsync(POLL_MS);
		}
		const removed = await launchctlWithin(["bootout", target], HANDSHAKE_MS);
		if (!removed.ok) { return await finish(Result.err(removed.error)); }
		loaded = false;
		const conn = shake.conn as Connection;
		const _sent = conn.send(framed(JSON.stringify(inherited).asBytes()));
		const ackBy = Date.now() + HANDSHAKE_MS;
		while (shake.got.length == 0) {
			if (shake.closed || Date.now() >= ackBy) {
				conn.close();
				return await finish(Result.err(`${target}: waiting for inherited-state acknowledgement (job removed)`));
			}
			await sleepAsync(POLL_MS);
		}
		conn.close();
		return await finish(Result.ok(undefined));
	}

	// The launchd job's process: fork, let the job's own process end, and exec the child afresh in a
	// new session, so it starts with no state the fork left half-initialised.
	export function detachFromJob(socket: string): string {
		const _gone = env.delete(DETACH_ENV);
		const failed = haroDetachExec(argBlock([execPath, SENTINEL, socket]));
		return `detaching from the launchd job failed (${failed})`;
	}

	export async function receiveFromLauncher(socket: string): Promise<Result<string[], string>> {
		const deadline = Date.now() + HANDSHAKE_MS;
		while (getppid() != 1) {
			if (Date.now() >= deadline) { return Result.err("the launcher did not exit"); }
			await sleepAsync(1);
		}
		const dialed = await connectToUnix(socket, HANDSHAKE_MS);
		if (!dialed.ok) { return Result.err(`cannot reach the launcher at ${socket}`); }
		const conn = dialed.value;
		const shake = new Handshake();
		conn.start(
			(chunk: uint8[]): void => { shake.got.append(chunk); },
			(_reason): void => { shake.closed = true; },
		);
		const by = Date.now() + HANDSHAKE_MS;
		let payload = unframed(shake.got);
		while (payload === null) {
			if (shake.closed || Date.now() >= by) {
				conn.close();
				return Result.err("the launcher sent no inherited state");
			}
			await sleepAsync(POLL_MS);
			payload = unframed(shake.got);
		}
		const parsed = JSON.parse<Inherited>((payload as uint8[]).asString());
		if (!parsed.ok) {
			conn.close();
			return Result.err(`unreadable inherited state: ${parsed.error}`);
		}
		const restored = restore(parsed.value);
		if (!restored.ok) {
			conn.close();
			return Result.err(restored.error);
		}
		const _acked = conn.send([1]);
		conn.whenIdle((): void => { conn.close(); });
		return Result.ok(parsed.value.args);
	}

	export function bundledExe(): string {
		const real = realpath(execPath);
		return real.endsWith(BUNDLE_TAIL) ? real : execPath;
	}

	// A holder makes itself the responsible process for privacy prompts, instead of the app or
	// terminal that started it, by re-executing once with the disclaim attribute.
	export function holderDisclaim(args: string[]): string | null {
		const marked = env.get(RESPONSIBLE_ENV) == `${getpid()}`;
		const _gone = env.delete(RESPONSIBLE_ENV);
		if (marked) { return null; }
		const _set = env.set(RESPONSIBLE_ENV, `${getpid()}`);
		const failed = haroExecDisclaimed(argBlock([bundledExe(), ...args]));
		return `cannot disclaim holder responsibility (${failed})`;
	}

	function graphicSession(): int32 | null {
		const info: uint32[] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
		if (getaudit_addr(info as Span<uint32> as Ptr<void>, 48) != 0) { return null; }
		return (info[10] & AUDIT_GRAPHIC_FLAG) != 0 ? info[9] as int32 : null;
	}

	// A holder registers as an accessory application, so its coalition stays represented after GUI
	// programs started in its terminals quit.
	export async function holderCheckIn(): Promise<Result<void, string>> {
		if (!bundledExe().endsWith(BUNDLE_TAIL)) { return Result.ok(undefined); }
		const session = graphicSession();
		if (session === null) { return Result.ok(undefined); }
		const usable = await launchctlWithin(["print", `login/${session}`], GUI_CHECK_MS);
		if (!usable.ok) { return Result.err("GUI login unavailable; retaining headless holder startup"); }
		const framework = dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_LAZY | RTLD_GLOBAL);
		if (framework === null) { return Result.err("cannot load AppKit"); }
		const classPtr = dlsym(framework, "objc_getClass");
		const selectorPtr = dlsym(framework, "sel_registerName");
		const sendPtr = dlsym(framework, "objc_msgSend");
		if (classPtr === null || selectorPtr === null || sendPtr === null) {
			return Result.err("AppKit Objective-C runtime unavailable");
		}
		const cls = classPtr as ObjcClass;
		const sel = selectorPtr as ObjcSelector;
		const send = sendPtr as ObjcSend;
		const sendLong = sendPtr as ObjcSendLong;
		const pool = send(cls("NSAutoreleasePool"), sel("new"));
		const app = send(cls("NSApplication"), sel("sharedApplication"));
		const _policy = sendLong(app, sel("setActivationPolicy:"), ACCESSORY_POLICY);
		const _launched = send(app, sel("finishLaunching"));
		const _drained = send(pool, sel("drain"));
		if (app === null) { return Result.err("cannot register holder as an accessory application"); }
		return Result.ok(undefined);
	}

	export function launchdUsable(): boolean { return !bySsh(); }
}

test "a launchd value escapes XML and refuses control characters" {
	const ok = xml("a&b<c>\"d\"\te");
	assert ok.ok && ok.value == "a&amp;b&lt;c&gt;&quot;d&quot;\te";
	assert !xml("bell\u0007").ok;
}

test "the job runs the sentinel, never the verb, and carries the handshake socket" {
	const p = plist("/x/Haro Server.app/Contents/MacOS/haro-server", "/home", "/l/server.log", "dev.haro.server.1.2", "/tmp/d/ready", 18);
	assert p.ok;
	assert p.value.includes(`<array><string>/x/Haro Server.app/Contents/MacOS/haro-server</string><string>${SENTINEL}</string></array>`);
	assert p.value.includes(`<key>${DETACH_ENV}</key><string>/tmp/d/ready</string>`);
	assert p.value.includes("<key>RunAtLoad</key><false/>") && p.value.includes("<key>AbandonProcessGroup</key><true/>");
	assert p.value.includes("<key>Umask</key><integer>18</integer>");
}

test "only our finished jobs a minute old are stale" {
	const list = "PID\tStatus\tLabel\n-\t0\tdev.haro.server.10.1000\n-\t0\tdev.haro.server.11.100000\n42\t0\tdev.haro.server.12.1000\n-\t0\tcom.other.1000\n";
	const stale = staleLabels(list, 100000);
	assert stale.length == 1 && stale[0] == "dev.haro.server.10.1000", stale.join(",");
}

test "job diagnostics report spawn state without the environment" {
	const state = "job = {\n\tstate = spawn scheduled\n\truns = 0\n\tpid = 42\n\tenvironment = {\n\t\tSECRET = private\n\t}\n\tlast exit code = 1\n}";
	assert jobState(state) == "state = spawn scheduled; runs = 0; pid = 42; last exit code = 1";
	assert jobState("job = {\n}") == "no spawn state reported";
}

test "inherited state crosses the handshake framed" {
	const payload = JSON.stringify({ args: ["run", "--detach"], env: ["A=1"], limits: [{ resource: 8, soft: 256 as uint64, hard: 9223372036854775807 as uint64 }] } as Inherited).asBytes();
	const bytes = framed(payload);
	assert unframed(bytes.slice(0, 3)) === null && unframed(bytes.slice(0, bytes.length - 1)) === null;
	const back = JSON.parse<Inherited>((unframed(bytes) as uint8[]).asString());
	assert back.ok && back.value.args.join(" ") == "run --detach" && back.value.limits[0].hard == 9223372036854775807 as uint64;
}

test "the job's plist is exactly this text" {
	const p = plist("/x/haro-server", "/home", "/l/s.log", "l.1", "/tmp/d/r", 18);
	assert p.ok && p.value ==
		`<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>` +
		`<key>Label</key><string>l.1</string>` +
		`<key>ProgramArguments</key><array><string>/x/haro-server</string>` +
		`<string>--haro-launchd</string></array>` +
		`<key>EnvironmentVariables</key><dict>` +
		`<key>HARO_LAUNCHD_DETACH</key><string>/tmp/d/r</string></dict>` +
		`<key>WorkingDirectory</key><string>/home</string>` +
		`<key>StandardInPath</key><string>/dev/null</string>` +
		`<key>StandardOutPath</key><string>/dev/null</string>` +
		`<key>StandardErrorPath</key><string>/l/s.log</string>` +
		`<key>ProcessType</key><string>Interactive</string>` +
		`<key>RunAtLoad</key><false/><key>KeepAlive</key><false/>` +
		`<key>AbandonProcessGroup</key><true/>` +
		`<key>Umask</key><integer>18</integer></dict></plist>`,
		p.ok ? p.value : p.error;
}

test "the handshake frame is a little-endian u32 length, then its bytes" {
	assert framed([104, 105]).join(" ") == "2 0 0 0 104 105";
	const long = framed("x".repeat(0x010203).asBytes());
	assert long.slice(0, 4).join(" ") == "3 2 1 0";
	assert unframed([2, 0, 0, 0, 104, 105, 9])?.join(" ") == "104 105";
}
