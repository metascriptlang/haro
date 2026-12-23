import { ensureDir, readFile } from "std/fs";
import { execPath } from "std/process";
import { startDetached } from "../../process/detached";
import { Invocation, runArgs } from "../cli";
import { SERVER_START_MS, answeringPid } from "../control";
import { coreLockHeld } from "../core";
import { coreLockPath } from "../statePaths";
import { socketPath } from "../transport";
import { lastLines, logIn, rotated, stateDirOf } from "./stateLog";

when (macos) {
	import { DIRECT_ENV } from "../launchd/inherited";
	import { launchdUsable } from "../launchd/launch";
	import { throughLaunchd } from "./launchd";
}

const LOCK_WAIT_MS: int32 = 15000;
const START_POLL_MS: int32 = 50;
const LOG_TAIL_LINES: int32 = 20;

function startDirectly(inv: Invocation, log: string): Result<void, string> {
	const args = [execPath, ...runArgs(inv)];
	when (macos) {
		return startDetached(args, log, `${DIRECT_ENV}=1 `);
	} else {
		return startDetached(args, log);
	}
}

async function answeredByLockOwner(
	socket: string,
): Promise<Result<int32 | null, string>> {
	const lock = coreLockPath(socket);
	const deadline = Date.now() + SERVER_START_MS;
	while (coreLockHeld(lock)) {
		const pid = await answeringPid(socket);
		if (pid !== null) { return Result.ok(pid); }
		if (Date.now() >= deadline) {
			return Result.err(
				`the server that holds ${lock} did not answer or exit ` +
					`within ${SERVER_START_MS / 1000} s`,
			);
		}
		await sleepAsync(START_POLL_MS);
	}
	return Result.ok(null);
}

function stillStarting(waitedMs: float64, lockHeld: () => boolean): boolean {
	return waitedMs < LOCK_WAIT_MS ||
		(waitedMs < SERVER_START_MS && lockHeld());
}

async function answered(socket: string): Promise<Result<int32, string>> {
	const lock = coreLockPath(socket);
	const began = Date.now();
	while (stillStarting(
		Date.now() - began, (): boolean => coreLockHeld(lock),
	)) {
		const pid = await answeringPid(socket);
		if (pid !== null) { return Result.ok(pid); }
		await sleepAsync(START_POLL_MS);
	}
	const waited = Math.round((Date.now() - began) / 1000);
	return Result.err(
		`the Haro server did not answer at ${socket} within ${waited} s`,
	);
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
	const other = await answeredByLockOwner(socket);
	if (!other.ok) {
		say(other.error);
		return 1;
	}
	if (other.value !== null) {
		say(`haro server ${other.value} serves ${socket}, logging to ${log}`);
		return 0;
	}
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
	if (pid.ok) {
		say(`haro server ${pid.value} serves ${socket}, logging to ${log}`);
		return 0;
	}
	const said = readFile(log);
	say(`${pid.error}; ${log} ends:`);
	if (said.ok) { say(lastLines(said.value, LOG_TAIL_LINES)); }
	return 1;
}

test "a starter waits on a server that holds its lock while it reads a slow config, and not on one that is gone" {
	const held = (): boolean => true;
	const gone = (): boolean => false;
	assert stillStarting(0, gone);
	assert stillStarting(LOCK_WAIT_MS, held);
	assert !stillStarting(LOCK_WAIT_MS, gone);
	assert !stillStarting(SERVER_START_MS, held);
}
