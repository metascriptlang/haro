import { spawn as spawnProcess } from "std/process";
import { NativePty, spawn } from "../../src/pty/pty";
import { clientDriver } from "./client";
import { Driver, answering, run } from "./driver";
import { COLS, ROWS } from "./panes";
import { cpuMs } from "./process";
import { failed, record } from "./report";

export const DONE_MARK = "#DONE#";
export const DONE_PRINT = "printf '#DO%s\\n' 'NE#'";
export const FLOOD_TIMEOUT_MS: float64 = 600000;
export const MB: float64 = 1000000.0;
const LINE = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ" +
	"0123456789abcdefg";

export function makeFile(
	path: string,
	megabytes: int32,
	source: string = `yes ${LINE}`,
): Result<float64, string> {
	const bytes = (megabytes as int64) * 1048576;
	const made = spawnProcess("/bin/sh", [
		"-c",
		`${source} | head -c ${bytes} > '${path}'`,
	]);
	if (!made.ok) { return Result.err(`flood file: ${made.error.message}`); }
	const done = made.value.wait(300000);
	made.value.close();
	if (!done.ok) { return Result.err(`flood file: ${done.error.message}`); }
	return Result.ok(bytes as float64);
}

export async function floodOnce(
	mode: string,
	rep: int32,
	d: Driver,
	file: string,
	fileBytes: float64,
): Promise<Result<float64, string>> {
	const p = d.panes[0];
	try await answering(d, p);
	const cpuBefore = cpuMs();
	const at = performance.now();
	const ran = await run(
		d,
		p,
		`cat '${file}'; ${DONE_PRINT}\n`,
		DONE_MARK,
		FLOOD_TIMEOUT_MS,
	);
	const clientCpu = cpuMs() - cpuBefore;
	const serverCpu = await d.close();
	if (!ran.ok) {
		const mbDone = (p.watch.bytes as float64) / MB;
		const seconds = (performance.now() - at) / 1000.0;
		record(mode, "flood_until_cut", rep, [
			{ key: "mb_s", value: mbDone / seconds },
		]);
		failed(
			mode,
			"flood",
			rep,
			{ key: "failed_after_mb", value: mbDone },
			`${ran.error} after ${mbDone.toFixed(1)} MB`,
		);
		return Result.ok(-1);
	}
	const ms = ran.value;
	const mb = fileBytes / MB;
	record(mode, "flood", rep, [
		{ key: "mb_s", value: mb / (ms / 1000.0) },
		{ key: "ms", value: ms },
		{ key: "client_cpu_ms_per_mb", value: clientCpu / mb },
	]);
	return serverCpu;
}

export async function idleServerCpu(): Promise<Result<float64, string>> {
	const d = try await clientDriver();
	try await answering(d, d.panes[0]);
	return await d.close();
}

export function ceiling(
	rep: int32,
	file: string,
	fileBytes: float64,
): Result<void, string> {
	const at = performance.now();
	const opened = NativePty.spawn(`cat '${file}'`, COLS, ROWS);
	if (!opened.ok) {
		return Result.err(`ceiling spawn: ${opened.error.toString()}`);
	}
	const pty = opened.value;
	let buf: Vec<uint8> = new Array(65536);
	let total: int64 = 0;
	while (true) {
		const ready = pty.wait(100);
		if (!ready.ok) { break; }
		if (!ready.value) {
			if (pty.exitCode() !== null) { break; }
			continue;
		}
		const got = pty.read(buf, buf.length);
		if (!got.ok) { break; }
		total += got.value as int64;
	}
	const ms = performance.now() - at;
	pty.close();
	record("pty_only", "flood", rep, [
		{ key: "mb_s", value: fileBytes / MB / (ms / 1000.0) },
		{ key: "ms", value: ms },
		{ key: "pty_bytes", value: total as float64 },
	]);
	return Result.ok(null);
}
