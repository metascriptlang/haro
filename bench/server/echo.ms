import { percentile } from "../stats";
import {
	Driver,
	SETUP_TIMEOUT_MS,
	answering,
	bytesOf,
	pause,
	run,
	waitFor,
} from "./driver";
import { FLOOD_TIMEOUT_MS } from "./flood";
import { BenchPane } from "./panes";
import { Pair, failed, pool, record, spread } from "./report";
import { noteKey } from "./trace";
import { expect } from "./watch";

const ECHO_KEYS: int32 = 500;
const KEY_GAP_MS: float64 = 5;
const KEY_TIMEOUT_MS: float64 = 5000;
const FLOOD_LEAD_MS: float64 = 500;
const INTERRUPT: uint8 = 0x03;
const PROMPT = "PR> ";

struct Echoes {
	latencies: Vec<float64>;
	arrivals: Vec<float64>;
	failure: string;
}

async function echoes(
	d: Driver,
	p: BenchPane,
	measure: string,
	keys: int32,
): Promise<Echoes> {
	let got: Echoes = { latencies: [], arrivals: [], failure: "" };
	for (let i: int32 = 0; i < keys; i++) {
		const key = (97 + i % 26) as uint8;
		p.watch.expect([key]);
		const at = performance.now();
		d.input(p, [key]);
		const seen = await waitFor(
			d,
			p,
			(): boolean => p.watch.heldAt >= 0,
			KEY_TIMEOUT_MS,
		);
		if (!seen.ok) {
			got.failure = seen.error;
			return got;
		}
		if (!seen.value) {
			got.failure = `key ${i} never echoed`;
			return got;
		}
		got.latencies.push(p.watch.heldAt - at);
		if (p.watch.arrivedAt >= 0) { got.arrivals.push(p.watch.arrivedAt - at); }
		noteKey({
			measure: measure,
			pane: p.id as int32,
			ordinal: p.sent - 1,
			sentAt: at,
			first: p.watch.first,
			last: p.watch.last,
			arrivedAt: p.watch.arrivedAt,
			shownAt: p.watch.heldAt,
		});
		const paused = await pause(d, p, KEY_GAP_MS);
		if (!paused.ok) {
			got.failure = paused.error;
			return got;
		}
	}
	return got;
}

function keysDone(e: Echoes): Pair {
	return { key: "failed_after_keys", value: e.latencies.length as float64 };
}

async function stopped(
	d: Driver,
	flood: BenchPane,
): Promise<Result<float64, string>> {
	flood.watch.expect(bytesOf(PROMPT));
	const at = performance.now();
	d.input(flood, [INTERRUPT]);
	const back = try await waitFor(
		d,
		flood,
		(): boolean => flood.watch.heldAt >= 0,
		FLOOD_TIMEOUT_MS,
	);
	if (!back) { return Result.err("^C never brought the prompt back"); }
	return Result.ok(flood.watch.heldAt - at);
}

export async function measuredEcho(
	mode: string,
	measure: string,
	rep: int32,
	d: Driver,
	echo: BenchPane,
	keys: int32 = ECHO_KEYS,
): Promise<boolean> {
	const reseedsBefore = d.reseeds();
	const busyBefore = d.busyMs();
	const began = performance.now();
	const _reset = d.takeLongestMs();
	const got = await echoes(d, echo, measure, keys);
	if (got.arrivals.length > 0) {
		const busy = (d.busyMs() - busyBefore) / (performance.now() - began);
		record(mode, `${measure}_split`, rep, [
			{ key: "to_client_p50_ms", value: percentile(got.arrivals, 0.5) },
			{ key: "to_client_p999_ms", value: percentile(got.arrivals, 0.999) },
			{ key: "client_busy_share", value: busy },
			{ key: "longest_batch_ms", value: d.takeLongestMs() },
			{ key: "n", value: got.arrivals.length as float64 },
		]);
	}
	pool(mode, measure, got.latencies);
	const reseeds: Pair = {
		key: "reseeds",
		value: (d.reseeds() - reseedsBefore) as float64,
	};
	if (got.failure != "") {
		failed(mode, measure, rep, keysDone(got), got.failure);
		record(mode, `${measure}_reseeds`, rep, [reseeds]);
		return false;
	}
	let pairs = spread(got.latencies);
	pairs.push(reseeds);
	record(mode, measure, rep, pairs);
	return true;
}

async function loadedEcho(
	mode: string,
	measure: string,
	rep: int32,
	d: Driver,
	echo: BenchPane,
	flood: BenchPane,
	load: string,
): Promise<Result<boolean, string>> {
	d.input(flood, bytesOf(load));
	try await pause(d, flood, FLOOD_LEAD_MS);
	if (!(await measuredEcho(mode, measure, rep, d, echo))) {
		return Result.ok(false);
	}
	const _back = try await stopped(d, flood);
	return Result.ok(true);
}

export async function rawEcho(
	d: Driver,
	p: BenchPane,
): Promise<Result<void, string>> {
	const cat = "stty raw -echo; echo R''EADY; exec cat\n";
	const _raw = try await run(d, p, cat, "READY", SETUP_TIMEOUT_MS);
	return await pause(d, p, 200);
}

export async function session(
	mode: string,
	rep: int32,
	d: Driver,
	file: string,
): Promise<Result<void, string>> {
	const echo = d.panes[0];
	try await answering(d, echo);
	const flood = try await d.split();
	try await answering(d, flood);
	try await rawEcho(d, echo);
	if (!(await measuredEcho(mode, "echo_idle", rep, d, echo))) {
		return Result.ok(null);
	}
	d.input(flood, bytesOf("yes\n"));
	try await pause(d, flood, FLOOD_LEAD_MS);
	const stopMs = await stopped(d, flood);
	if (!stopMs.ok) {
		failed(mode, "ctrl_c_yes", rep, { key: "failed", value: 1 }, stopMs.error);
		return Result.ok(null);
	}
	record(mode, "ctrl_c_yes", rep, [{ key: "ms", value: stopMs.value }]);
	const catLoad = `while :; do cat '${file}'; done\n`;
	if (
		!(try await loadedEcho(
			mode,
			"echo_loaded_cat",
			rep,
			d,
			echo,
			flood,
			catLoad,
		))
	) {
		return Result.ok(null);
	}
	const _yes = try await loadedEcho(
		mode,
		"echo_loaded_yes",
		rep,
		d,
		echo,
		flood,
		"yes\n",
	);
	return Result.ok(null);
}
