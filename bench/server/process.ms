import { readFile, removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import {
	ChildProcess,
	ChildStream,
	execPath,
	spawn as spawnProcess,
} from "std/process";
import { askStop } from "../../src/server/control";
import { MAX_SCREEN_BYTES } from "../../src/server/protocol";
import { Server, start } from "../../src/server/serve";
import { connectToUnix, socketPath } from "../../src/server/transport";
import { DEFAULT_DIVIDER_CELLS } from "../../src/workspace/workspace";
import { hasFlag } from "../flags";
import { SHELL_COMMAND } from "./panes";
import { keepTrace } from "./trace";

when (!windows) {
	@include("sys/resource.h");

	extern struct TimeVal from "struct timeval" {
		tv_sec: int64;
		tv_usec: int64;
	}
	extern struct Usage from "struct rusage" {
		ru_utime: TimeVal;
		ru_stime: TimeVal;
	}
	extern function getrusage(who: int32, ref usage: Usage): int32;

	function msOf(t: TimeVal): float64 {
		return (t.tv_sec as float64) * 1000.0 + (t.tv_usec as float64) / 1000.0;
	}
}

const SERVER_START_MS: float64 = 10000;
const RUSAGE_SELF: int32 = 0;

export function cpuMs(): float64 {
	when (windows) {
		return 0;
	} else {
		let u: Usage = {};
		const _got = getrusage(RUSAGE_SELF, u);
		return msOf(u.ru_utime) + msOf(u.ru_stime);
	}
}

export class ServerProc {
	readonly dir: string;
	readonly path: string;
	readonly child: ChildProcess;
	trace: string = "";

	constructor(dir: string, path: string, child: ChildProcess) {
		this.dir = dir;
		this.path = path;
		this.child = child;
	}
}

let servers: int32 = 0;

export async function startServer(
	packing: boolean = true,
): Promise<Result<ServerProc, string>> {
	servers += 1;
	const dir = join(tmpDir(), `haro-bench-${Date.now()}-${servers}`);
	const path = join(dir, "s.sock");
	const launched = spawnProcess("/usr/bin/env", [
		`HARO_SOCKET=${path}`,
		`HARO_SERVER_TRACE=${join(dir, "trace.tsv")}`,
		execPath,
		"--serve",
		packing ? "--pack" : "--no-pack",
	]);
	if (!launched.ok) {
		return Result.err(`server spawn: ${launched.error.message}`);
	}
	const deadline = performance.now() + SERVER_START_MS;
	while (performance.now() < deadline) {
		const probe = await connectToUnix(path, 1000);
		if (probe.ok) {
			probe.value.close();
			return Result.ok(new ServerProc(dir, path, launched.value));
		}
		await sleepAsync(20);
	}
	launched.value.close();
	return Result.err(`the server never answered at ${path}`);
}

export async function stopServer(
	s: ServerProc,
): Promise<Result<float64, string>> {
	const stopped = await askStop(s.path);
	let said = "";
	const deadline = performance.now() + 10000;
	while (performance.now() < deadline) {
		const got = s.child.read(ChildStream.Stdout, 10000);
		if (!got.ok || got.value.ended) { break; }
		said += got.value.data;
	}
	const _waited = s.child.wait(5000);
	for (const line of s.child.takeStderr().split("\n")) {
		if (
			line != "" && !line.includes("serving") && !line.includes("stop asked")
		) {
			console.log(`SERVER LOG ${line}`);
		}
	}
	s.child.close();
	const traced = readFile(join(s.dir, "trace.tsv"));
	if (traced.ok) { keepTrace(traced.value); }
	const _removed = removeAll(s.dir);
	if (!stopped.ok) { return Result.err(stopped.error); }
	for (const line of said.split("\n")) {
		if (line.startsWith("cpu ")) {
			return Result.ok(parseFloat(line.slice(4)));
		}
	}
	return Result.err(`the server reported no cpu line: ${said}`);
}

export async function serveBench(): Promise<int32> {
	const started = await Server.start({
		launch: {
			command: SHELL_COMMAND,
			shellScripts: null,
			startIn: null,
			originCwd: false,
		},
		socket: socketPath(),
		dividerCells: DEFAULT_DIVIDER_CELLS,
		tailnet: null,
		screenLimit: MAX_SCREEN_BYTES,
		log: (line: string): void => { console.error(line); },
		kept: "",
		resumeAgents: false,
		resumeAfterMs: 0,
	});
	if (!started.ok) {
		console.error(`bench server: ${started.error}`);
		return 1;
	}
	started.value.packing = !hasFlag("--no-pack");
	const code = await started.value.finished;
	console.log(`cpu ${cpuMs()}`);
	return code;
}
