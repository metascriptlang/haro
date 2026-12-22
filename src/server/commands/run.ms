import { ensureDir, isDir } from "std/fs";
import { homeDir } from "std/os";
import { cwd, env, execPath } from "std/process";
import { Config, defaults, dividerCellsOf } from "../../config/config";
import { load } from "../../config/source";
import { configPath } from "../../config/paths";
import { Invocation, tailnetChoice } from "../cli";
import { answeringPid } from "../control";
import {
	CoreLock,
	holderSocketRefusal,
	launchHolder,
	linkHolders,
} from "../core";
import { HolderLink } from "../holderLink";
import { HolderStart } from "../paneHost";
import { serveOn } from "../serve";
import { coreLockPath, keptWorkspacePath, stateDir } from "../statePaths";
import { socketPath } from "../transport";
import { resourceRoot } from "./resources";
import { leaveSession } from "./session";
import { logIn, logged, stateDirOf } from "./stateLog";

when (!windows) {
	import { takeCoreLock } from "../core";
}

when (macos) {
	import { DIRECT_ENV } from "../launchd/inherited";
	import { launchdUsable } from "../launchd/launch";
	import { throughLaunchd } from "./launchd";

	// A detached run started directly (an older launcher, or a fallback without
	// the marker) moves into a launchd job of its own before it takes the core
	// lock, as `start` would have.
	async function relaunched(
		inv: Invocation,
		fromLaunchd: boolean,
	): Promise<boolean> {
		const direct = env.get(DIRECT_ENV) != "";
		const _cleared = env.delete(DIRECT_ENV);
		if (!inv.detach || direct || fromLaunchd || !launchdUsable()) {
			return false;
		}
		const dir = stateDirOf(inv);
		return ensureDir(dir).ok && await throughLaunchd(inv, logIn(dir));
	}
}

function loadedConfig(assets: string, metascript: string): Config {
	const path = configPath();
	const loaded = load(path, `${assets}/haro`, metascript);
	if (loaded.ok) { return loaded.value.config; }
	logged(
		`haro server: ${path} not used, defaults instead: ${loaded.error}`,
	);
	return defaults();
}

function startFolder(config: Config): string | null {
	const folder = config.startDirectory(false, homeDir());
	if (folder === null || isDir(folder)) { return folder; }
	logged(
		`haro server: workingDirectory ${folder} does not exist, ` +
			`so shells start in ${cwd()}`,
	);
	return null;
}

struct Core {
	holder: HolderStart | null;
	adopted: HolderLink[];
}

when (!windows) {
	function refused(why: string, code: int32): Result<Core, int32> {
		logged(`haro server: ${why}`);
		return Result.err(code);
	}

	// The error is the code this process exits with.
	async function claimCore(inv: Invocation): Promise<Result<Core, int32>> {
		const socket = socketPath();
		const tooLong = holderSocketRefusal(socket);
		if (tooLong !== null) { return refused(tooLong, 1); }
		const dir = stateDirOf(inv);
		for (const needed of [dir, stateDir()]) {
			if (!ensureDir(needed).ok) {
				return refused(`cannot create the state directory ${needed}`, 1);
			}
		}
		const lockPath = coreLockPath(socket);
		const lock = takeCoreLock(lockPath, socket);
		if (lock == CoreLock.Failed) {
			return refused(`${lockPath} could not be opened`, 1);
		}
		if (lock == CoreLock.Held) {
			return refused(
				`${lockPath} is held by another server, ` +
					"which serves or is handing over; this one exits",
				0,
			);
		}
		const running = await answeringPid(socket);
		if (running !== null) {
			return refused(
				`another server already answers at ${socket} (pid ${running})`,
				1,
			);
		}
		const log = logIn(dir);
		return Result.ok({
			holder: (): Promise<Result<HolderLink, string>> =>
				launchHolder(execPath, socket, log, logged),
			adopted: await linkHolders(socket, logged),
		});
	}
}

export async function run(
	inv: Invocation,
	fromLaunchd: boolean,
): Promise<int32> {
	when (macos) {
		if (await relaunched(inv, fromLaunchd)) { return 0; }
	}
	if (inv.detach) { leaveSession(); }
	const root = resourceRoot();
	const assets = `${root}/assets`;
	const bundled = `${root}/metascript`;
	const metascript = isDir(bundled) ? bundled : `${homeDir()}/.metascript`;
	const config = loadedConfig(assets, metascript);
	let core: Core = { holder: null, adopted: [] };
	when (!windows) {
		const claimed = await claimCore(inv);
		if (!claimed.ok) { return claimed.error; }
		core = claimed.value;
	}
	return await serveOn({
		config: config,
		shellScripts: config.shellIntegration ? `${assets}/shell` : null,
		startIn: startFolder(config),
		dividerCells: dividerCellsOf(config),
		kept: keptWorkspacePath(socketPath()),
	}, tailnetChoice(inv, config), logged, core.holder, core.adopted);
}
