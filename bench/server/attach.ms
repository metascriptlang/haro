import { attach } from "../../src/client/link";
import { seededVt } from "../../src/pty/remote";
import { free, vtBuild } from "../../src/vt/vt";
import {
	ATTACH_TIMEOUT_MS,
	Client,
	attachClient,
	detachClient,
	driverOf,
	linked,
} from "./client";
import { SETUP_TIMEOUT_MS, answering, run } from "./driver";
import { DONE_MARK, DONE_PRINT } from "./flood";
import { COLS, ROWS } from "./panes";
import { ServerProc, startServer, stopServer } from "./process";
import { Pair, record } from "./report";

const SCROLLBACK_LINES: int32 = 50000;

async function attachOnce(
	path: string,
	build: string,
): Promise<Result<Vec<Pair>, string>> {
	const at = performance.now();
	const link = try await linked(path);
	const got = await attach(link, build, COLS, ROWS, ATTACH_TIMEOUT_MS);
	if (!got.ok) { return Result.err(`attach: ${got.error.why}`); }
	const attachedAt = performance.now();
	let bytes = 0;
	for (const screen of got.value.screens) {
		bytes += screen.seed.bytes.length;
		const vt = screen.seed.seededVt();
		if (!vt.ok) { return Result.err(`seed: ${vt.error.toString()}`); }
		vt.value.free();
	}
	const seededAt = performance.now();
	link.detach();
	await sleepAsync(50);
	return Result.ok([
		{ key: "attach_ms", value: attachedAt - at },
		{ key: "seed_ms", value: seededAt - attachedAt },
		{ key: "total_ms", value: seededAt - at },
		{ key: "bytes", value: bytes as float64 },
	]);
}

async function attaches(
	s: ServerProc,
	label: string,
	reps: int32,
): Promise<Result<void, string>> {
	for (let rep: int32 = 1; rep <= reps; rep++) {
		record(
			"client",
			`attach_${label}_native`,
			rep,
			try await attachOnce(s.path, vtBuild()),
		);
		record(
			"client",
			`attach_${label}_vtbytes`,
			rep,
			try await attachOnce(s.path, "bench-other-build"),
		);
	}
	return Result.ok(null);
}

export async function readyThenDetach(
	c: Client,
): Promise<Result<void, string>> {
	const d = driverOf(
		c,
		async (): Promise<Result<float64, string>> => Result.ok(0),
	);
	try await answering(d, d.panes[0]);
	detachClient(c);
	return Result.ok(null);
}

export async function fillThenDetach(
	c: Client,
	timeoutMs: float64,
): Promise<Result<void, string>> {
	const d = driverOf(c, async (): Promise<Result<float64, string>> =>
		Result.ok(0));
	const fill = `seq 1 ${SCROLLBACK_LINES}; ${DONE_PRINT}\n`;
	const _filled = try await run(d, d.panes[0], fill, DONE_MARK, timeoutMs);
	detachClient(c);
	return Result.ok(null);
}

export async function attachRun(reps: int32): Promise<Result<void, string>> {
	const s = try await startServer();
	try await readyThenDetach(try await attachClient(s));
	try await attaches(s, "empty", reps);
	try await fillThenDetach(try await attachClient(s), SETUP_TIMEOUT_MS);
	try await attaches(s, "50k", reps);
	const _cpu = try await stopServer(s);
	return Result.ok(null);
}
