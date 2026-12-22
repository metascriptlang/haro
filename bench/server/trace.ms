import { percentile } from "../stats";
import { Pair, record } from "./report";

export struct KeyRow {
	measure: string;
	pane: int32;
	ordinal: int32;
	sentAt: float64;
	first: int64;
	last: int64;
	arrivedAt: float64;
	shownAt: float64;
}

struct ServerIn {
	pane: int32;
	ordinal: int32;
	receivedAt: float64;
	wroteAt: float64;
}

struct ServerOut {
	pane: int32;
	seq: int64;
	readAt: float64;
	handedAt: float64;
	sentAt: float64;
}

struct ServerTrace {
	ins: Vec<ServerIn>;
	outs: Vec<ServerOut>;
	jumps: Vec<float64>;
}

let keyRows: Vec<KeyRow> = [];
let lastTrace = "";

const STAGES: string[] = [
	"to_server",
	"to_pty",
	"to_read",
	"to_hand",
	"to_socket",
	"to_client",
	"parse",
];
const WORST_SHOWN: int32 = 3;

export function noteKey(row: KeyRow): void {
	keyRows.push(row);
}

export function dropKeys(): void {
	keyRows = [];
}

export function keepTrace(text: string): void {
	lastTrace = text;
}

function matchedOut(
	outs: Vec<ServerOut>,
	k: KeyRow,
	wroteAt: float64,
): ServerOut | null {
	let fallback: ServerOut | null = null;
	for (const o of outs) {
		if (o.pane != k.pane || o.seq < k.first || o.seq > k.last) { continue; }
		if (o.readAt >= wroteAt) { return o; }
		fallback = o;
	}
	return fallback;
}

function stagesOf(k: KeyRow, i: ServerIn, o: ServerOut): Vec<float64> {
	return [
		i.receivedAt - k.sentAt,
		i.wroteAt - i.receivedAt,
		o.readAt - i.wroteAt,
		o.handedAt - o.readAt,
		o.sentAt - o.handedAt,
		k.arrivedAt - o.sentAt,
		k.shownAt - k.arrivedAt,
	];
}

function traceOf(text: string): ServerTrace {
	let trace: ServerTrace = { ins: [], outs: [], jumps: [] };
	for (const line of text.split("\n")) {
		const f = line.split("\t");
		if (f[0] == "in" && f.length == 5) {
			trace.ins.push({
				pane: parseInt(f[1]) as int32,
				ordinal: parseInt(f[2]) as int32,
				receivedAt: parseFloat(f[3]),
				wroteAt: parseFloat(f[4]),
			});
		} else if (f[0] == "out" && f.length == 6) {
			trace.outs.push({
				pane: parseInt(f[1]) as int32,
				seq: parseInt(f[2]) as int64,
				readAt: parseFloat(f[3]),
				handedAt: parseFloat(f[4]),
				sentAt: parseFloat(f[5]),
			});
		} else if (f[0] == "jump" && f.length == 4) {
			trace.jumps.push(parseFloat(f[2]));
		}
	}
	return trace;
}

function keyStages(trace: ServerTrace, k: KeyRow): Vec<float64> | null {
	if (k.first < 0) { return null; }
	const i = trace.ins.find((r: ServerIn): boolean =>
		r.pane == k.pane && r.ordinal == k.ordinal);
	if (i === undefined || i.wroteAt < 0) { return null; }
	const o = matchedOut(trace.outs, k, i.wroteAt);
	if (o === null || o.sentAt < 0) { return null; }
	const stages: Vec<float64> | null = stagesOf(k, i, o);
	return stages;
}

function described(total: float64, stages: Vec<float64>): string {
	const each = stages.map((v: float64, s: number): string =>
		`${STAGES[s]}=${v.toFixed(2)}`);
	return `${total.toFixed(2)} ms: ${each.join(" ")}`;
}

function jumpPairs(
	jumps: Vec<float64>,
	from: float64,
	until: float64,
): Vec<Pair> {
	const inWindow = jumps.filter((at: float64): boolean =>
		at >= from && at <= until).length;
	const seconds = Math.max(0.001, (until - from) / 1000.0);
	return [
		{ key: "jumps", value: inWindow as float64 },
		{ key: "jumps_per_s", value: (inWindow as float64) / seconds },
	];
}

function printWorst(
	measure: string,
	rep: int32,
	totals: Vec<float64>,
	lines: Vec<string>,
): void {
	let order = totals.map((t: float64, at: number): int32 => at as int32);
	order.sort((a: int32, b: int32): number => totals[b] - totals[a]);
	for (let w = 0; w < Math.min(WORST_SHOWN, order.length); w++) {
		console.log(`STAGES ${measure} rep=${rep} worst ${lines[order[w]]}`);
	}
}

function reportMeasure(measure: string, rep: int32, trace: ServerTrace): void {
	const keys = keyRows.filter((k: KeyRow): boolean => k.measure == measure);
	let columns: Vec<Vec<float64>> = [];
	for (const _name of STAGES) { columns.push([]); }
	let totals: Vec<float64> = [];
	let lines: Vec<string> = [];
	for (const k of keys) {
		const stages = keyStages(trace, k);
		if (stages === null) { continue; }
		for (let s = 0; s < stages.length; s++) { columns[s].push(stages[s]); }
		const total = k.shownAt - k.sentAt;
		totals.push(total);
		lines.push(described(total, stages));
	}
	let pairs: Vec<Pair> = [];
	for (let s = 0; s < STAGES.length; s++) {
		pairs.push({
			key: `${STAGES[s]}_p50`,
			value: percentile(columns[s], 0.5),
		});
		pairs.push({
			key: `${STAGES[s]}_p999`,
			value: percentile(columns[s], 0.999),
		});
	}
	const last = keys[keys.length - 1];
	for (const p of jumpPairs(trace.jumps, keys[0].sentAt, last.shownAt)) {
		pairs.push(p);
	}
	const unmatched = keys.length - totals.length;
	pairs.push({ key: "unmatched", value: unmatched as float64 });
	pairs.push({ key: "n", value: totals.length as float64 });
	record("client", `${measure}_stages`, rep, pairs);
	printWorst(measure, rep, totals, lines);
}

export function stageReport(rep: int32): void {
	const trace = traceOf(lastTrace);
	let measures: string[] = [];
	for (const k of keyRows) {
		if (!measures.includes(k.measure)) { measures.push(k.measure); }
	}
	for (const measure of measures) { reportMeasure(measure, rep, trace); }
	dropKeys();
	lastTrace = "";
}
