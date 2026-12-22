import { linkTo } from "../../src/client/link";
import { sshDial } from "../../src/client/ssh";
import { predict } from "../../src/controller/predict";
import { vtBuild } from "../../src/vt/vt";
import { fillThenDetach, readyThenDetach } from "./attach";
import {
	ATTACH_TIMEOUT_MS,
	Client,
	clientOf,
	detachClient,
	driverOf,
} from "./client";
import { Driver, SETUP_TIMEOUT_MS, answering, pause } from "./driver";
import { measuredEcho, rawEcho } from "./echo";
import { FLOOD_TIMEOUT_MS, MB, floodOnce } from "./flood";
import { COLS, ROWS } from "./panes";
import { ServerProc, startServer, stopServer } from "./process";
import {
	REMOTE_HOST,
	RelayProc,
	fakeSsh,
	settledWire,
	startRelay,
	stopRelay,
	wireBytes,
} from "./relay";
import { record } from "./report";
import { dropKeys } from "./trace";

export const REMOTE_RTTS: float64[] = [50, 100, 300];
const REMOTE_KEYS: int32 = 100;

async function dialFar(
	s: ServerProc,
	relay: RelayProc,
): Promise<Result<Client, string>> {
	const got = await linkTo(
		sshDial(REMOTE_HOST, relay.listen),
		(): void => {},
		vtBuild(),
		COLS,
		ROWS,
		ATTACH_TIMEOUT_MS,
	);
	if (!got.ok) { return Result.err(`remote attach: ${got.error.why}`); }
	const c = try clientOf(got.value.link, got.value.attached);
	got.value.link.measure((ms: float64): void => {});
	const deadline = performance.now() + SETUP_TIMEOUT_MS;
	while (got.value.link.rttMs === null) {
		if (performance.now() > deadline) {
			return Result.err("no round trip was measured");
		}
		await sleepAsync(10);
	}
	return Result.ok(c);
}

let lastWire: float64 = 0;

async function farDriver(
	rttMs: float64,
	packing: boolean,
): Promise<Result<Driver, string>> {
	const s = try await startServer(packing);
	const relayed = await startRelay(s, rttMs);
	if (!relayed.ok) {
		const _stopped = await stopServer(s);
		return Result.err(relayed.error);
	}
	const r = relayed.value;
	const faked = fakeSsh(s);
	const dialed: Result<Client, string> = faked.ok
		? await dialFar(s, r)
		: Result.err(faked.error);
	if (!dialed.ok) {
		stopRelay(r);
		const _stopped = await stopServer(s);
		return Result.err(dialed.error);
	}
	const c = dialed.value;
	return Result.ok(driverOf(c, async (): Promise<Result<float64, string>> => {
		lastWire = await settledWire(r);
		detachClient(c);
		stopRelay(r);
		return await stopServer(s);
	}));
}

export async function farEcho(
	rttMs: float64,
	rep: int32,
): Promise<Result<void, string>> {
	const mode = `far_${rttMs}`;
	const d = try await farDriver(rttMs, true);
	const echo = d.panes[0];
	try await answering(d, echo);
	try await rawEcho(d, echo);
	const _off = await measuredEcho(
		mode,
		"echo_predict_off",
		rep,
		d,
		echo,
		REMOTE_KEYS,
	);
	d.input(echo, [0x0d]);
	try await pause(d, echo, rttMs * 2 + 100);
	echo.predicting = true;
	echo.term.decor.ahead.predict(true, rttMs);
	const missesBefore = echo.term.decor.ahead.misses;
	const _on = await measuredEcho(
		mode,
		"echo_predict_on",
		rep,
		d,
		echo,
		REMOTE_KEYS,
	);
	record(mode, "echo_predict_on_shown", rep, [
		{ key: "predicted_keys", value: echo.predicted as float64 },
		{
			key: "misses",
			value: (echo.term.decor.ahead.misses - missesBefore) as float64,
		},
	]);
	const closed = await d.close();
	if (!closed.ok) { return Result.err(closed.error); }
	dropKeys();
	return Result.ok(null);
}

export async function farFlood(
	rep: int32,
	file: string,
	fileBytes: float64,
	packing: boolean,
	kind: string,
): Promise<Result<void, string>> {
	const mode = `far_100_${kind}_${packing ? "packed" : "plain"}`;
	const d = try await farDriver(100, packing);
	const serverCpu = try await floodOnce(mode, rep, d, file, fileBytes);
	dropKeys();
	if (serverCpu < 0) { return Result.ok(null); }
	record(mode, "flood_wire", rep, [
		{ key: "wire_mb", value: lastWire / MB },
		{ key: "wire_per_pty_byte", value: lastWire / fileBytes },
		{ key: "server_cpu_ms_per_mb", value: serverCpu / (fileBytes / MB) },
	]);
	return Result.ok(null);
}

async function farAttaches(
	s: ServerProc,
	r: RelayProc,
	mode: string,
	label: string,
	reps: int32,
): Promise<Result<void, string>> {
	for (let rep: int32 = 1; rep <= reps; rep++) {
		const before = wireBytes(r);
		const at = performance.now();
		const got = await linkTo(
			sshDial(REMOTE_HOST, r.listen),
			(): void => {},
			vtBuild(),
			COLS,
			ROWS,
			ATTACH_TIMEOUT_MS,
		);
		if (!got.ok) { return Result.err(`far attach: ${got.error.why}`); }
		const ms = performance.now() - at;
		let bytes = 0;
		for (const screen of got.value.attached.screens) {
			bytes += screen.seed.bytes.length;
		}
		got.value.link.detach();
		const wire = (await settledWire(r)) - before;
		record(mode, `attach_${label}`, rep, [
			{ key: "attach_ms", value: ms },
			{ key: "screen_bytes", value: bytes as float64 },
			{ key: "wire_bytes", value: wire },
		]);
	}
	return Result.ok(null);
}

export async function farAttach(
	reps: int32,
	packing: boolean,
): Promise<Result<void, string>> {
	const mode = packing ? "far_100_packed" : "far_100_plain";
	const s = try await startServer(packing);
	const r = try await startRelay(s, 100);
	try fakeSsh(s);
	try await readyThenDetach(try await dialFar(s, r));
	try await farAttaches(s, r, mode, "empty", reps);
	try await fillThenDetach(try await dialFar(s, r), FLOOD_TIMEOUT_MS);
	try await farAttaches(s, r, mode, "50k", reps);
	stopRelay(r);
	const _cpu = try await stopServer(s);
	return Result.ok(null);
}
