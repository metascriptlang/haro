import { ensureDir, readFile } from "std/fs";
import { ChildStream, execPath, spawn as spawnProcess } from "std/process";
import { Invocation, runArgs } from "../cli";
import { answeringPid } from "../control";
import { socketPath } from "../transport";
import { lastLines, logIn, rotated, stateDirOf } from "./stateLog";

when (macos) {
	import { DIRECT_ENV } from "../launchd/inherited";
	import { launchdUsable } from "../launchd/launch";
	import { throughLaunchd } from "./launchd";
}

const START_WAIT_MS: int32 = 10000;
const START_POLL_MS: int32 = 50;
const LOG_TAIL_LINES: int32 = 20;
const SHELL_WAIT_MS: int32 = 5000;

function startDirectly(inv: Invocation, log: string): Result<void, string> {
	let mark = "";
	when (macos) { mark = `${DIRECT_ENV}=1 `; }
	const detach = `log=$1; shift; ${mark}"$@" </dev/null >>"$log" 2>&1 &`;
	const launched = spawnProcess("/bin/sh", [
		"-c",
		detach,
		"haro-server",
		log,
		execPath,
		...runArgs(inv),
	]);
	if (!launched.ok) {
		return Result.err(
			`starting ${execPath} failed: ${launched.error.message}`,
		);
	}
	const shell = launched.value;
	const _drained = shell.read(ChildStream.Stdout, SHELL_WAIT_MS);
	const _waited = shell.wait(SHELL_WAIT_MS);
	shell.close();
	return Result.ok(null);
}

async function answered(socket: string): Promise<int32 | null> {
	const deadline = Date.now() + START_WAIT_MS;
	while (Date.now() < deadline) {
		const pid = await answeringPid(socket);
		if (pid !== null) { return pid; }
		await sleepAsync(START_POLL_MS);
	}
	return null;
}

export async function start(
	inv: Invocation,
	say: (line: string) => void,
): Promise<int32> {
	const socket = socketPath();
	const running = await answeringPid(socket);
	if (running !== null) {
		say(`a Haro server already answers at ${socket} (pid ${running})`);
		return 1;
	}
	if (execPath == "") {
		say(
			"the OS does not report this program's path, " +
				"so it cannot start itself",
		);
		return 1;
	}
	const dir = stateDirOf(inv);
	if (!ensureDir(dir).ok) {
		say(`cannot create the state directory ${dir}`);
		return 1;
	}
	const log = logIn(dir);
	rotated(log);
	let launchd = false;
	when (macos) {
		launchd = launchdUsable() && await throughLaunchd(inv, log);
	}
	if (!launchd) {
		const launched = startDirectly(inv, log);
		if (!launched.ok) {
			say(launched.error);
			return 1;
		}
	}
	const pid = await answered(socket);
	if (pid !== null) {
		say(`haro server ${pid} serves ${socket}, logging to ${log}`);
		return 0;
	}
	const said = readFile(log);
	say(
		`the Haro server did not answer at ${socket} ` +
			`within ${START_WAIT_MS / 1000} s; ${log} ends:`,
	);
	if (said.ok) { say(lastLines(said.value, LOG_TAIL_LINES)); }
	return 1;
}
