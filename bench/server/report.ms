import { hostname } from "std/os";
import { env } from "std/process";
import { percentile } from "../stats";

export struct Pair {
	key: string;
	value: float64;
}

struct Row {
	mode: string;
	measure: string;
	rep: int32;
	pairs: Vec<Pair>;
}

let header = "";
let rows: Vec<Row> = [];

function osName(): string {
	when (macos) {
		return "macos";
	} else when (windows) {
		return "windows";
	} else {
		return "linux";
	}
}

export function openReport(kind: string = ""): void {
	const commit = env.get("BENCH_COMMIT");
	const msc = env.get("BENCH_MSC");
	const built = msc != "" ? msc.replaceAll(" ", "_") : "unknown";
	header = `host=${hostname()} os=${osName()} ` +
		`commit=${commit != "" ? commit : "unknown"} msc=${built}${kind}`;
}

export function record(
	mode: string,
	measure: string,
	rep: int32,
	pairs: Vec<Pair>,
): void {
	rows.push({ mode: mode, measure: measure, rep: rep, pairs: pairs });
	const fields = pairs
		.map((p: Pair): string => `${p.key}=${p.value.toFixed(3)}`)
		.join(" ");
	const repText = rep < 0 ? "all" : `${rep}`;
	console.log(
		`RESULT ${header} mode=${mode} measure=${measure} rep=${repText} ${fields}`,
	);
}

export function failed(
	mode: string,
	measure: string,
	rep: int32,
	done: Pair,
	why: string,
): void {
	record(mode, measure, rep, [done]);
	console.log(
		`FAILED ${header} mode=${mode} measure=${measure} rep=${rep} why=${why}`,
	);
}

export function spread(values: Vec<float64>): Vec<Pair> {
	return [
		{ key: "p50_ms", value: percentile(values, 0.5) },
		{ key: "p99_ms", value: percentile(values, 0.99) },
		{ key: "p999_ms", value: percentile(values, 0.999) },
		{ key: "max_ms", value: percentile(values, 1.0) },
		{ key: "n", value: values.length as float64 },
	];
}

struct Pool {
	mode: string;
	measure: string;
	values: Vec<float64>;
}

let pools: Vec<Pool> = [];

export function pool(
	mode: string,
	measure: string,
	values: Vec<float64>,
): void {
	for (let i = 0; i < pools.length; i++) {
		if (pools[i].mode == mode && pools[i].measure == measure) {
			for (const v of values) { pools[i].values.push(v); }
			return;
		}
	}
	pools.push({ mode: mode, measure: measure, values: [...values] });
}

export function recordPools(): void {
	for (const p of pools) { record(p.mode, p.measure, -1, spread(p.values)); }
}

function valuesOf(mode: string, measure: string, key: string): Vec<float64> {
	let out: Vec<float64> = [];
	for (const r of rows) {
		if (r.mode != mode || r.measure != measure || r.rep < 0) { continue; }
		for (const p of r.pairs) {
			if (p.key == key) { out.push(p.value); }
		}
	}
	return out;
}

function pooledValue(
	mode: string,
	measure: string,
	key: string,
): float64 | null {
	for (const r of rows) {
		if (r.mode != mode || r.measure != measure || r.rep >= 0) { continue; }
		for (const p of r.pairs) {
			if (p.key == key) { return p.value; }
		}
	}
	return null;
}

function cell(values: Vec<float64>): string {
	if (values.length == 0) { return "-"; }
	const mid = percentile(values, 0.5);
	const low = percentile(values, 0.0);
	const high = percentile(values, 1.0);
	return `${mid.toFixed(2)} [${low.toFixed(2)}..${high.toFixed(2)}]`;
}

export function table(): void {
	let lines: Vec<string> = [];
	lines.push(`## ${header}`);
	lines.push("median [min..max] over reps; echo pooled = all keys of all reps");
	lines.push("| measure | key | in-process | client/server |");
	lines.push("|---|---|---|---|");
	let shown: Vec<string> = [];
	for (const r of rows) {
		if (r.rep < 0 || r.mode == "pty_only") { continue; }
		for (const p of r.pairs) {
			const id = `${r.measure} ${p.key}`;
			if (shown.includes(id) || p.key == "n") { continue; }
			shown.push(id);
			const local = cell(valuesOf("inproc", r.measure, p.key));
			const remote = cell(valuesOf("client", r.measure, p.key));
			lines.push(`| ${r.measure} | ${p.key} | ${local} | ${remote} |`);
		}
	}
	for (const measure of ["echo_idle", "echo_loaded_cat", "echo_loaded_yes"]) {
		for (const key of ["p50_ms", "p99_ms", "p999_ms", "max_ms"]) {
			const local = pooledValue("inproc", measure, key);
			const remote = pooledValue("client", measure, key);
			const l = local === null ? "-" : local.toFixed(2);
			const c = remote === null ? "-" : remote.toFixed(2);
			lines.push(`| ${measure} pooled | ${key} | ${l} | ${c} |`);
		}
	}
	const ceiling = cell(valuesOf("pty_only", "flood", "mb_s"));
	lines.push(`| flood ceiling (pty only) | mb_s | ${ceiling} | |`);
	console.log(lines.join("\n"));
}

export function farTable(): void {
	let lines: Vec<string> = [];
	lines.push(`## ${header}`);
	lines.push("median [min..max] over reps");
	lines.push("| mode | measure | key | value |");
	lines.push("|---|---|---|---|");
	let shown: Vec<string> = [];
	for (const r of rows) {
		if (r.rep < 0) { continue; }
		for (const p of r.pairs) {
			const id = `${r.mode} ${r.measure} ${p.key}`;
			if (shown.includes(id) || p.key == "n") { continue; }
			shown.push(id);
			const value = cell(valuesOf(r.mode, r.measure, p.key));
			lines.push(`| ${r.mode} | ${r.measure} | ${p.key} | ${value} |`);
		}
	}
	console.log(lines.join("\n"));
}
