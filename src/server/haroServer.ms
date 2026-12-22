import { appendFile, chmod, ensureDir, exists, fileSize, isDir, readFile, realpath, removeAll, rename, writeFile } from "std/fs";
import { dirname, join, resolve } from "std/fs/path";
import { homeDir, tmpDir } from "std/os";
import { ChildStream, argv, cwd, env, execPath, exit, spawn as spawnProcess } from "std/process";
import { defaults, dividerCellsOf } from "../config/config";
import { configPath } from "../config/paths";
import { load } from "../config/source";
import { Invocation, USAGE, Verb, coreLockPath, keptWorkspacePath, paneIdOf, parseArgs, runArgs, stateDir, tailnetChoice } from "./cli";
import { answeringPid, askAgent, askFocus, askRestart, askStatus, askStop, nobody } from "./control";
import { HookAction, hookRecord, recordRefusal } from "./agents";
import { readBytes } from "std/io";

const HOOK_INPUT_BYTES: int32 = 1048576;
import { PANE_ID_ENV } from "../controller/ptySpec";
import { PaneId } from "../workspace/tree";
import { proxy } from "./proxy";
import { HARO_BUILD } from "./buildVersion";
import { serveOn } from "./serve";
import { CoreLock, holderSocketRefusal, launchHolder, linkHolders, takeCoreLock } from "./core";
import { HolderStart } from "./paneHost";
import { HolderLink } from "./holderLink";
import { GRACE_MS, Holder, start as startHolder } from "./holderServer";
import { vtBuild } from "../vt/vt";
import { socketPath } from "./transport";
import { installMacosBundle, installPlainServer } from "../client/serverInstall";
import { run as runCmd } from "../client/serverProcess";
import { answersVersion, versionLine } from "../client/serverVersion";
import { stamped } from "./logTime";

when (!windows) {
	@include("unistd.h");

	extern function setsid(): int32;
}
when (macos) {
	import { holderCheckIn, holderDisclaim } from "./launchd/holder";
	import { DIRECT_ENV } from "./launchd/inherited";
	import { DETACH_ENV, SENTINEL } from "./launchd/job";
	import {
		detachFromJob,
		launchThroughLaunchd,
		launchdUsable,
		receiveFromLauncher,
	} from "./launchd/launch";

	class Started { throughLaunchd: boolean = false; }

	const started = new Started();

	function launchdFallback(log: string, error: string): void {
		const reason = `haro server: launchd startup failed; starting directly (may end with the launching app): ${error}`;
		logged(reason);
		const _noted = appendFile(log, `${reason}\n`);
	}

	// A detached run started directly (an older launcher, or a fallback without the marker) moves into
	// a launchd job of its own before it takes the core lock, as `start` would have.
	async function relaunchedThroughLaunchd(inv: Invocation): Promise<boolean> {
		const direct = env.get(DIRECT_ENV) != "";
		const _cleared = env.delete(DIRECT_ENV);
		if (!inv.detach || direct || started.throughLaunchd || !launchdUsable()) { return false; }
		const dir = stateDirOf(inv);
		if (!ensureDir(dir).ok) { return false; }
		const log = join(dir, LOG_NAME);
		const via = await launchThroughLaunchd(execPath, runArgs(inv), log, logged);
		if (!via.ok) { launchdFallback(log, via.error); }
		return via.ok;
	}
}

const LOG_NAME = "server.log";
const LOG_ROTATE_BYTES: number = 8 * 1024 * 1024;
const START_WAIT_MS: int32 = 10000;
const START_POLL_MS: int32 = 50;
const LOG_TAIL_LINES: int32 = 20;
const SHELL_WAIT_MS: int32 = 5000;

function say(line: string): void {
	console.log(line);
}

function logged(line: string): void {
	console.error(stamped(line));
}

function stateDirOf(inv: Invocation): string {
	const chosen = inv.stateDir;
	return chosen !== null ? chosen : stateDir();
}

export function resourceRootOf(executable: string, fallback: string): string {
	if (executable == "") { return fallback; }
	const beside = dirname(executable);
	if (isDir(`${beside}/assets`)) { return beside; }
	const bundled = `${dirname(beside)}/Resources`;
	return beside.endsWith("/Contents/MacOS") && isDir(`${bundled}/assets`) ? bundled : fallback;
}

function resourceRoot(): string {
	return resourceRootOf(realpath(execPath), cwd());
}

async function run(inv: Invocation): Promise<int32> {
	when (macos) {
		if (await relaunchedThroughLaunchd(inv)) { return 0; }
	}
	if (inv.detach) {
		when (!windows) { const _session = setsid(); }
	}
	const root = resourceRoot();
	const assets = `${root}/assets`;
	const bundled = `${root}/metascript`;
	const metascript = isDir(bundled) ? bundled : `${homeDir()}/.metascript`;
	const path = configPath();
	let config = defaults();
	const loaded = load(path, `${assets}/haro`, metascript);
	if (loaded.ok) {
		config = loaded.value.config;
	} else {
		logged(`haro server: ${path} not used, defaults instead: ${loaded.error}`);
	}
	let holder: HolderStart | null = null;
	let adopted: HolderLink[] = [];
	when (!windows) {
		const socket = socketPath();
		const tooLong = holderSocketRefusal(socket);
		if (tooLong !== null) {
			logged(`haro server: ${tooLong}`);
			return 1;
		}
		const dir = stateDirOf(inv);
		if (!ensureDir(dir).ok) {
			logged(`haro server: cannot create the state directory ${dir}`);
			return 1;
		}
		if (!ensureDir(stateDir()).ok) {
			logged(`haro server: cannot create the state directory ${stateDir()}`);
			return 1;
		}
		const lockPath = coreLockPath(socket);
		const lock = takeCoreLock(lockPath, socket);
		if (lock == CoreLock.Failed) {
			logged(`haro server: ${lockPath} could not be opened`);
			return 1;
		}
		if (lock == CoreLock.Held) {
			logged(`haro server: ${lockPath} is held by another server, which serves or is handing over; this one exits`);
			return 0;
		}
		const running = await answeringPid(socket);
		if (running !== null) {
			logged(`haro server: another server already answers at ${socket} (pid ${running})`);
			return 1;
		}
		const log = join(dir, LOG_NAME);
		holder = (): Promise<Result<HolderLink, string>> => launchHolder(execPath, socket, log, logged);
		adopted = await linkHolders(socket, logged);
	}
	let startIn = config.startDirectory(false, homeDir());
	if (startIn !== null && !isDir(startIn)) {
		logged(`haro server: workingDirectory ${startIn} does not exist, so shells start in ${cwd()}`);
		startIn = null;
	}
	return await serveOn({
		config: config,
		shellScripts: config.shellIntegration ? `${assets}/shell` : null,
		startIn: startIn,
		dividerCells: dividerCellsOf(config),
		kept: keptWorkspacePath(socketPath()),
	}, tailnetChoice(inv, config), logged, holder, adopted);
}

function rotated(log: string): void {
	if (exists(log) && fileSize(log) > LOG_ROTATE_BYTES) { const _moved = rename(log, `${log}.1`); }
}

function lastLines(text: string, count: int32): string {
	const lines = text.trimEnd().split("\n");
	return lines.slice(Math.max(0, lines.length - count)).join("\n");
}

async function start(inv: Invocation, say: (line: string) => void): Promise<int32> {
	const socket = socketPath();
	const running = await answeringPid(socket);
	if (running !== null) {
		say(`a Haro server already answers at ${socket} (pid ${running})`);
		return 1;
	}
	if (execPath == "") {
		say("the OS does not report this program's path, so it cannot start itself");
		return 1;
	}
	const dir = stateDirOf(inv);
	if (!ensureDir(dir).ok) {
		say(`cannot create the state directory ${dir}`);
		return 1;
	}
	const log = join(dir, LOG_NAME);
	rotated(log);
	let launchd = false;
	when (macos) {
		if (launchdUsable()) {
			const via = await launchThroughLaunchd(execPath, runArgs(inv), log, logged);
			launchd = via.ok;
			if (!via.ok) { launchdFallback(log, via.error); }
		}
	}
	if (!launchd) {
		let mark = "";
		when (macos) { mark = `${DIRECT_ENV}=1 `; }
		const detach = `log=$1; shift; ${mark}"$@" </dev/null >>"$log" 2>&1 &`;
		const launched = spawnProcess("/bin/sh", ["-c", detach, "haro-server", log, execPath, ...runArgs(inv)]);
		if (!launched.ok) {
			say(`starting ${execPath} failed: ${launched.error.message}`);
			return 1;
		}
		const shell = launched.value;
		const _drained = shell.read(ChildStream.Stdout, SHELL_WAIT_MS);
		const _waited = shell.wait(SHELL_WAIT_MS);
		shell.close();
	}
	const deadline = Date.now() + START_WAIT_MS;
	while (Date.now() < deadline) {
		const pid = await answeringPid(socket);
		if (pid !== null) {
			say(`haro server ${pid} serves ${socket}, logging to ${log}`);
			return 0;
		}
		await sleepAsync(START_POLL_MS);
	}
	const said = readFile(log);
	say(`the Haro server did not answer at ${socket} within ${START_WAIT_MS / 1000} s; ${log} ends:`);
	if (said.ok) { say(lastLines(said.value, LOG_TAIL_LINES)); }
	return 1;
}

function paneFromEnv(): Result<PaneId, string> {
	const given = env.get(PANE_ID_ENV);
	if (given == "") {
		return Result.err(`no --pane and no ${PANE_ID_ENV}: run it in a Haro pane or name the pane`);
	}
	const parsed = paneIdOf(given);
	return parsed.ok ? parsed : Result.err(`${PANE_ID_ENV}: ${parsed.error}`);
}

async function focus(inv: Invocation): Promise<int32> {
	const direction = inv.direction;
	if (direction === null) { throw new Error("focus parsed without a direction"); }
	const named = inv.pane;
	const pane: Result<PaneId, string> = named !== null ? Result.ok(named) : paneFromEnv();
	if (!pane.ok) {
		logged(`haro-server focus: ${pane.error}`);
		return 2;
	}
	const moved = await askFocus(socketPath(), pane.value, direction);
	if (!moved.ok) {
		logged(`haro-server focus: ${moved.error}`);
		return 1;
	}
	return 0;
}

async function agent(inv: Invocation): Promise<int32> {
	if (inv.hook && inv.pane === null && env.get(PANE_ID_ENV) == "") { return 0; }
	const named = inv.pane;
	const pane: Result<PaneId, string> = named !== null ? Result.ok(named) : paneFromEnv();
	if (!pane.ok) {
		logged(`haro-server agent: ${pane.error}`);
		return 2;
	}
	let name = inv.agent ?? "";
	let session = inv.session;
	if (inv.hook && name != "") {
		const heard = hookRecord(readBytes(HOOK_INPUT_BYTES).toString());
		if (heard.action == HookAction.Skip) { return 0; }
		session = heard.session;
		if (heard.action == HookAction.Clear) { name = ""; }
	}
	if (name != "") {
		const refusal = recordRefusal(name, session, inv.agentArgs);
		if (refusal != "") {
			logged(`haro-server agent: ${refusal}`);
			return 2;
		}
	}
	const recorded = await askAgent(socketPath(), pane.value, name, session, inv.agentArgs);
	if (!recorded.ok) {
		logged(`haro-server agent: ${recorded.error}`);
		return 1;
	}
	return 0;
}

async function status(): Promise<int32> {
	const got = await askStatus(socketPath());
	if (!got.ok) {
		say(got.error);
		return 1;
	}
	const report = got.value;
	say(`pid ${report.pid}`);
	for (const l of report.listeners) { say(`listening ${l}`); }
	say(`attached clients ${report.clients.length}`);
	for (const c of report.clients) { say(`  ${c}`); }
	return 0;
}

// A planned restart: the running server hands its programs to its holders and exits, and this binary
// starts the next server, which takes them over.
async function restart(inv: Invocation): Promise<int32> {
	const socket = socketPath();
	const got = await askRestart(socket);
	if (!got.ok) {
		say(got.error);
		return 1;
	}
	say(`haro server ${got.value} handed its programs over`);
	return await start(inv, say);
}

async function stop(): Promise<int32> {
	const socket = socketPath();
	const got = await askStop(socket);
	if (!got.ok) {
		say(got.error);
		return 1;
	}
	say(`haro server ${got.value} stopped`);
	return 0;
}

function logs(inv: Invocation): int32 {
	const log = join(stateDirOf(inv), LOG_NAME);
	const said = readFile(log);
	if (!said.ok) {
		say(`no log at ${log}: start writes it; a server under systemd or launchd logs where that manager logs`);
		return 1;
	}
	console.log(said.value.trimEnd());
	return 0;
}

async function install(inv: Invocation): Promise<int32> {
	if (inv.carried === null || inv.haroDir === null) {
		throw new Error("install invoked without carried and haroDir");
	}
	const here = cwd();
	const carried = resolve(inv.carried, here);
	const haroDir = resolve(inv.haroDir, here);
	const validate = async (exe: string): Promise<boolean> => {
		const ran = await runCmd([exe, "version"]);
		return ran.ok && ran.value.code == 0 && answersVersion(ran.value.out);
	};
	when (macos) {
		const r = await installMacosBundle(carried, haroDir, validate);
		if (!r.ok) { say(`haro-server install: ${r.error}`); return 1; }
		say(r.value);
		return 0;
	} else when (!windows) {
		const r = await installPlainServer(carried, haroDir, validate);
		if (!r.ok) { say(`haro-server install: ${r.error}`); return 1; }
		say(r.value);
		return 0;
	} else {
		say("haro-server install is not supported on Windows");
		return 1;
	}
}

async function bridged(inv: Invocation): Promise<int32> {
	const done = await proxy(socketPath(), async (): Promise<boolean> => (await start(inv, logged)) == 0);
	if (!done.ok) {
		logged(`haro-server proxy: ${done.error}`);
		return 1;
	}
	return 0;
}

async function hold(inv: Invocation): Promise<int32> {
	const socket = inv.socket;
	if (socket === null) { throw new Error("hold parsed without a socket"); }
	when (macos) {
		const refused = holderDisclaim(argv.slice(1));
		if (refused !== null) {
			logged(`haro holder: ${refused}`);
			return 1;
		}
		const registered = await holderCheckIn();
		if (!registered.ok) { logged(`haro holder: background app registration unavailable: ${registered.error}`); }
	}
	when (!windows) { const _session = setsid(); }
	const held = Holder.startHolder({
		socket: socket,
		build: HARO_BUILD,
		graceMs: GRACE_MS,
		launchCore: (): void => { const _starting = start(inv, logged); },
		log: logged,
	});
	if (!held.ok) {
		logged(`haro-server hold: ${held.error}`);
		return 1;
	}
	return await held.value.finished;
}

function version(): int32 {
	say(versionLine(vtBuild()));
	return 0;
}

async function main(args: string[]): Promise<int32> {
	when (windows) {
		say("haro-server does not run on Windows yet");
		return 1;
	}
	let given = args;
	when (macos) {
		if (args.length > 0 && args[0] == SENTINEL) {
			const socket = env.get(DETACH_ENV);
			if (socket != "") {
				logged(`haro server: ${detachFromJob(socket)}`);
				return 1;
			}
			if (args.length != 2) {
				logged(`haro server: ${SENTINEL} needs the launcher's socket`);
				return 2;
			}
			const received = await receiveFromLauncher(args[1]);
			if (!received.ok) {
				logged(`haro server: launchd detach failed: ${received.error}`);
				return 1;
			}
			given = received.value;
			started.throughLaunchd = true;
		}
	}
	const parsed = parseArgs(given);
	if (!parsed.ok) {
		console.error(`haro-server: ${parsed.error}\n\n${USAGE}`);
		return 2;
	}
	const inv = parsed.value;
	return match (inv.verb) {
		Verb.Run => await run(inv),
		Verb.Start => await start(inv, say),
		Verb.Proxy => await bridged(inv),
		Verb.Focus => await focus(inv),
		Verb.Agent => await agent(inv),
		Verb.Version => version(),
		Verb.Status => await status(),
		Verb.Stop => await stop(),
		Verb.Restart => await restart(inv),
		Verb.Logs => logs(inv),
		Verb.Install => await install(inv),
		Verb.Hold => await hold(inv),
		Verb.Help => {
			say(USAGE);
			0
		},
	};
}

when (!testBuild) {
	exit(await main(argv.slice(1)));
}

test "the server finds its assets beside its binary or in the app bundle it lives in" {
	const root = `${cwd()}/out/resourceRoot`;
	const plain = `${root}/plain`;
	const app = `${root}/Haro Server.app/Contents`;
	assert ensureDir(`${plain}/assets`).ok && ensureDir(`${app}/MacOS`).ok && ensureDir(`${app}/Resources/assets`).ok;
	assert resourceRootOf(`${plain}/haro-server`, "elsewhere") == plain;
	assert resourceRootOf(`${app}/MacOS/haro-server`, "elsewhere") == `${app}/Resources`;
	assert resourceRootOf(`${root}/bare/haro-server`, "elsewhere") == "elsewhere";
	assert resourceRootOf("", "elsewhere") == "elsewhere";
}

when (!macos && !windows) {
	function makeFakeServer(dir: string): void {
		const exe = join(dir, "haro-server");
		const versionOut = versionLine("0");
		const script = `#!/bin/sh\n[ "$1" = "version" ] && printf '${versionOut}\\n' && exit 0; exit 0\n`;
		if (!writeFile(exe, script).ok) { throw new Error(`cannot write fake server at ${exe}`); }
		if (!chmod(exe, 0o755).ok) { throw new Error(`cannot chmod fake server at ${exe}`); }
	}

	test "install handler stages resources beside the executable and returns 0" {
		const root = join(tmpDir(), `haro-install-cli-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		if (!ensureDir(carried).ok) { throw new Error("cannot create carried"); }
		makeFakeServer(carried);
		const resourceFiles = ["assets/shell/marker", "assets/haro/marker", "metascript/std/marker"];
		for (const f of resourceFiles) {
			const p = join(carried, f);
			if (!ensureDir(dirname(p)).ok || !writeFile(p, "resource").ok) {
				throw new Error(`cannot write resource ${f}`);
			}
		}
		const parsed = parseArgs(["install", carried, haroDir]);
		assert parsed.ok, parsed.ok ? "" : parsed.error;
		const code = await install(parsed.value);
		assert code == 0, `install returned ${code}`;
		const binPath = join(haroDir, "bin/haro-server");
		assert exists(binPath), `bin entry missing at ${binPath}`;
		const slot = dirname(realpath(binPath));
		for (const f of resourceFiles) {
			assert exists(join(slot, f)), `missing resource ${f} in slot ${slot}`;
		}
		const _gone = removeAll(root);
	}

	test "install handler rejects an invalid candidate and leaves the prior image active" {
		const root = join(tmpDir(), `haro-install-cli-inv-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		if (!ensureDir(carried).ok) { throw new Error("cannot create carried"); }
		makeFakeServer(carried);
		const r1 = parseArgs(["install", carried, haroDir]);
		assert r1.ok;
		assert (await install(r1.value)) == 0;
		const firstSlot = realpath(join(haroDir, "bin/haro-server"));
		if (!writeFile(join(carried, "haro-server"), "#!/bin/sh\necho wrong version\n").ok) {
			throw new Error("cannot write bad server");
		}
		const r2 = parseArgs(["install", carried, haroDir]);
		assert r2.ok;
		assert (await install(r2.value)) == 1, "expected exit 1 for invalid candidate";
		assert realpath(join(haroDir, "bin/haro-server")) == firstSlot, "prior image must remain active";
		const _gone = removeAll(root);
	}
}
