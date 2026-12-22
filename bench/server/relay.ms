import { chmod, ensureDir, exists, readFile, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import {
	ChildProcess,
	env,
	execPath,
	spawn as spawnProcess,
} from "std/process";
import { versionLine } from "../../src/client/serverVersion";
import { serverPath as remoteServerPath } from "../../src/server/paths";
import {
	DelayRelay,
	carriedBack,
	delayed,
	relay,
} from "../../src/server/delayRelay";
import { proxy } from "../../src/server/proxy";
import { socketPath } from "../../src/server/transport";
import { vtBuild } from "../../src/vt/vt";
import { argAfter } from "../flags";
import { ServerProc } from "./process";

export const REMOTE_HOST = "far";
const RELAY_COUNT_MS: int32 = 100;
const RELAY_START_MS: float64 = 10000;
const EXECUTABLE: int32 = 0o755;
const FAKE_SSH = `#!/bin/sh
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
shift
host="$1"
shift
HOME="$FAKE_REMOTES/$host"
export HOME
cd "$HOME" || exit 1
exec /bin/sh -c "$*"
`;

export async function proxyBench(): Promise<int32> {
	const done = await proxy(socketPath(), async (): Promise<boolean> => false);
	if (!done.ok) {
		console.error(`bench proxy: ${done.error}`);
		return 1;
	}
	return 0;
}

function relayArg(at: int32): string {
	return argAfter("--relay", at) ?? "";
}

export async function relayBench(): Promise<int32> {
	const countFile = relayArg(4);
	const made = DelayRelay.relay(
		relayArg(1),
		relayArg(2),
		delayed(parseFloat(relayArg(3))),
	);
	if (!made.ok) {
		console.error(`bench relay: ${made.error.toString()}`);
		return 1;
	}
	const r = made.value;
	while (true) {
		const _written = writeFile(countFile, `${r.carriedBack()}`);
		await sleepAsync(RELAY_COUNT_MS);
	}
	return 0;
}

export class RelayProc {
	readonly listen: string;
	readonly count: string;
	readonly child: ChildProcess;

	constructor(listen: string, count: string, child: ChildProcess) {
		this.listen = listen;
		this.count = count;
		this.child = child;
	}
}

export function wireBytes(r: RelayProc): float64 {
	const got = readFile(r.count);
	return got.ok ? parseFloat(got.value) : 0;
}

export async function settledWire(r: RelayProc): Promise<float64> {
	await sleepAsync(RELAY_COUNT_MS * 3);
	return wireBytes(r);
}

export async function startRelay(
	s: ServerProc,
	rttMs: float64,
): Promise<Result<RelayProc, string>> {
	const listen = join(join(s.dir, "relay"), "r.sock");
	const count = join(s.dir, "relay.count");
	const launched = spawnProcess(execPath, [
		"--relay",
		listen,
		s.path,
		`${rttMs}`,
		count,
	]);
	if (!launched.ok) {
		return Result.err(`relay spawn: ${launched.error.message}`);
	}
	const deadline = performance.now() + RELAY_START_MS;
	while (performance.now() < deadline) {
		if (exists(listen) && exists(count)) {
			return Result.ok(new RelayProc(listen, count, launched.value));
		}
		await sleepAsync(20);
	}
	launched.value.close();
	return Result.err(`the relay never listened at ${listen}`);
}

export function stopRelay(r: RelayProc): void {
	const _killed = r.child.kill();
	r.child.close();
}

function executable(path: string, text: string): Result<void, string> {
	if (
		!ensureDir(dirname(path)).ok ||
		!writeFile(path, text).ok ||
		!chmod(path, EXECUTABLE).ok
	) {
		return Result.err(`could not write ${path}`);
	}
	return Result.ok(null);
}

export function fakeSsh(s: ServerProc): Result<void, string> {
	const bin = join(s.dir, "bin");
	const remotes = join(s.dir, "remotes");
	try executable(join(bin, "ssh"), FAKE_SSH);
	const installed = join(
		join(join(remotes, REMOTE_HOST), ".haro"),
		remoteServerPath().slice(".haro/".length),
	);
	const script =
		`#!/bin/sh\ncase "$1" in\nversion) echo "${versionLine(vtBuild())}";;\n` +
		`proxy) exec "${execPath}" --proxy;;\n*) exit 2;;\nesac\n`;
	try executable(installed, script);
	const path = env.get("PATH");
	const _p = env.set("PATH", `${bin}:${path}`);
	const _r = env.set("FAKE_REMOTES", remotes);
	return Result.ok(null);
}
