import { ensureDir, removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { exit } from "std/process";
import { flagNumber, hasFlag } from "./flags";
import { attachRun } from "./server/attach";
import { clientDriver } from "./server/client";
import { Driver, localDriver } from "./server/driver";
import { session } from "./server/echo";
import { REMOTE_RTTS, farAttach, farEcho, farFlood } from "./server/far";
import {
	MB,
	ceiling,
	floodOnce,
	idleServerCpu,
	makeFile,
} from "./server/flood";
import { serveBench } from "./server/process";
import { proxyBench, relayBench } from "./server/relay";
import {
	farTable,
	openReport,
	record,
	recordPools,
	table,
} from "./server/report";
import { dropKeys, stageReport } from "./server/trace";

const MODES: string[] = ["inproc", "client"];

async function driverFor(mode: string): Promise<Result<Driver, string>> {
	return mode == "client" ? await clientDriver() : localDriver();
}

async function echoRep(
	mode: string,
	rep: int32,
	file: string,
): Promise<Result<void, string>> {
	const d = try await driverFor(mode);
	const ran = await session(mode, rep, d, file);
	const closed = await d.close();
	if (mode == "client") {
		stageReport(rep);
	} else {
		dropKeys();
	}
	if (!ran.ok) { return Result.err(`${mode} rep ${rep}: ${ran.error}`); }
	if (!closed.ok) {
		return Result.err(`${mode} rep ${rep} close: ${closed.error}`);
	}
	return Result.ok(null);
}

async function floodRep(
	mode: string,
	rep: int32,
	file: string,
	fileBytes: float64,
): Promise<Result<void, string>> {
	const d = try await driverFor(mode);
	const serverCpu = try await floodOnce(mode, rep, d, file, fileBytes);
	if (mode != "client" || serverCpu < 0) { return Result.ok(null); }
	const idle = try await idleServerCpu();
	record(mode, "flood_server", rep, [
		{
			key: "server_cpu_ms_per_mb",
			value: (serverCpu - idle) / (fileBytes / MB),
		},
		{ key: "server_idle_cpu_ms", value: idle },
	]);
	return Result.ok(null);
}

function workDir(): Result<string, string> {
	const dir = join(tmpDir(), `haro-bench-file-${Date.now()}`);
	if (!ensureDir(dir).ok) { return Result.err(`no dir ${dir}`); }
	return Result.ok(dir);
}

async function bench(): Promise<Result<void, string>> {
	const reps = flagNumber("--reps", 3) as int32;
	const floodMb = flagNumber("--flood-mb", 200) as int32;
	openReport();
	const dir = try workDir();
	const file = join(dir, "flood.txt");
	const fileBytes = try makeFile(file, floodMb);
	const floodOnly = hasFlag("--flood-only");
	for (let rep: int32 = 1; rep <= reps; rep++) {
		if (!floodOnly) {
			for (const mode of MODES) { try await echoRep(mode, rep, file); }
		}
		for (const mode of MODES) {
			try await floodRep(mode, rep, file, fileBytes);
		}
		try ceiling(rep, file, fileBytes);
	}
	recordPools();
	if (!hasFlag("--no-attach") && !floodOnly) { try await attachRun(reps); }
	const _removed = removeAll(dir);
	table();
	return Result.ok(null);
}

async function remoteBench(): Promise<Result<void, string>> {
	const reps = flagNumber("--reps", 3) as int32;
	const floodMb = flagNumber("--flood-mb", 50) as int32;
	openReport(" remote");
	const dir = try workDir();
	const file = join(dir, "flood.txt");
	const fileBytes = try makeFile(file, floodMb);
	const numbers = join(dir, "seq.txt");
	const numberBytes = try makeFile(numbers, floodMb, "seq 1 100000000");
	for (let rep: int32 = 1; rep <= reps; rep++) {
		if (!hasFlag("--no-echo")) {
			for (const rtt of REMOTE_RTTS) { try await farEcho(rtt, rep); }
		}
		if (!hasFlag("--no-flood")) {
			for (const packing of [true, false]) {
				try await farFlood(rep, file, fileBytes, packing, "line");
				try await farFlood(rep, numbers, numberBytes, packing, "seq");
			}
		}
	}
	if (!hasFlag("--no-attach")) {
		try await farAttach(reps, true);
		try await farAttach(reps, false);
	}
	const _removed = removeAll(dir);
	farTable();
	return Result.ok(null);
}

when (!testBuild) {
	if (hasFlag("--serve")) {
		exit(await serveBench());
	}
	if (hasFlag("--proxy")) {
		exit(await proxyBench());
	}
	if (hasFlag("--relay")) {
		exit(await relayBench());
	}
	const ran = hasFlag("--remote") ? await remoteBench() : await bench();
	if (!ran.ok) {
		console.log(`serverPath bench failed: ${ran.error}`);
		exit(1);
	}
	exit(0);
}
