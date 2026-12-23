export enum ProgramState {
	Idle,
	Working,
	Done,
	Blocked,
	Error,
}

export enum ProgramNeed {
	None,
	Permission,
	Question,
	Auth,
}

export struct ProgramReport {
	id: string;
	state: ProgramState;
	need: ProgramNeed;
	progress: int32;
	app: string;
	title: string;
	message: string;
}

export const MAX_PROGRAM_REPORTS: int32 = 256;

export interface ProgramReports {
	records: ProgramReport[];
	updatedAt: uint64[];
	revision: uint64;
	turns: uint64;
	error: string;
	replaying: boolean;
	workedBefore: boolean;
}

export function create(this typeof ProgramReports): ProgramReports {
	return {
		records: [], updatedAt: [], revision: 0, turns: 0, error: "",
		replaying: false, workedBefore: false,
	};
}

function rootWorking(this reports: ProgramReports): boolean {
	return reports.records.some((r: ProgramReport): boolean =>
		r.id == "" && r.state == ProgramState.Working);
}

function endTurn(this reports: ProgramReports, wasWorking: boolean): void {
	if (reports.replaying) { return; }
	if (wasWorking && !reports.rootWorking()) { reports.turns += 1; }
}

function keepWhere(this reports: ProgramReports, keep: (r: ProgramReport) => boolean): void {
	const records: ProgramReport[] = [];
	const updatedAt: uint64[] = [];
	for (let i = 0; i < reports.records.length; i++) {
		if (!keep(reports.records[i])) { continue; }
		records.push(reports.records[i]);
		updatedAt.push(reports.updatedAt[i]);
	}
	reports.records = records;
	reports.updatedAt = updatedAt;
}

export function clear(this reports: ProgramReports, id: string = ""): void {
	const wasWorking = reports.rootWorking();
	reports.keepWhere((r: ProgramReport): boolean =>
		id != "" && r.id != id && !r.id.startsWith(`${id}/`));
	reports.error = "";
	reports.revision += 1;
	reports.endTurn(wasWorking);
}

function finished(r: ProgramReport): boolean {
	return r.state == ProgramState.Done || r.state == ProgramState.Error;
}

export function settle(this reports: ProgramReports): void {
	if (reports.records.every(finished) && reports.error == "") { return; }
	const wasWorking = reports.rootWorking();
	reports.keepWhere(finished);
	reports.error = "";
	reports.revision += 1;
	reports.endTurn(wasWorking);
}

export function refuse(this reports: ProgramReports, error: string): void {
	reports.error = error;
	reports.revision += 1;
}

export function replace(this reports: ProgramReports, report: ProgramReport): void {
	const wasWorking = reports.rootWorking();
	reports.store(report);
	reports.endTurn(wasWorking);
}

function store(this reports: ProgramReports, report: ProgramReport): void {
	reports.revision += 1;
	const at = reports.records.findIndex((r: ProgramReport): boolean =>
		r.id == report.id);
	if (at >= 0) {
		reports.records[at] = report;
		reports.updatedAt[at] = reports.revision;
		return;
	}
	if (reports.records.length >= MAX_PROGRAM_REPORTS) {
		let oldest = 0;
		for (let i = 1; i < reports.updatedAt.length; i++) {
			if (reports.updatedAt[i] < reports.updatedAt[oldest]) { oldest = i; }
		}
		reports.records.splice(oldest, 1);
		reports.updatedAt.splice(oldest, 1);
	}
	reports.records.push(report);
	reports.updatedAt.push(reports.revision);
}

// The reports a pane's last server held: they live beside the screen, not in it, so a server that takes the
// pane over after a handover puts them back before the holder replays what followed.
export function restore(this reports: ProgramReports, records: ProgramReport[], turns: uint64): void {
	const kept = records.slice(Math.max(0, records.length - MAX_PROGRAM_REPORTS));
	reports.records = [];
	reports.updatedAt = [];
	for (const r of kept) {
		reports.revision += 1;
		reports.records.push(r);
		reports.updatedAt.push(reports.revision);
	}
	reports.revision += 1;
	reports.turns = turns;
}

export function replayOver(
	this reports: ProgramReports,
	records: ProgramReport[],
	turns: uint64,
): void {
	reports.restore(records, turns);
	reports.workedBefore = reports.rootWorking();
	reports.replaying = true;
}

export function endReplay(this reports: ProgramReports): void {
	if (!reports.replaying) { return; }
	reports.replaying = false;
	reports.revision += 1;
	reports.endTurn(reports.workedBefore);
}

export function appOf(reports: ProgramReport[], id: string): string {
	let key = id;
	while (true) {
		const report = reports.find((r: ProgramReport): boolean => r.id == key);
		if (report !== null && report.app != "") { return report.app; }
		if (key == "") { return ""; }
		const slash = key.lastIndexOf("/");
		key = slash < 0 ? "" : key.slice(0, slash);
	}
}

function sample(id: string, app: string): ProgramReport {
	return {
		id: id, state: ProgramState.Working, need: ProgramNeed.None,
		progress: -1, app: app, title: "", message: "",
	};
}

test "a report replaces every field, and app inheritance follows live ancestors" {
	const reports = ProgramReports.create();
	reports.replace(sample("", "build"));
	let child = sample("test/unit", "");
	child.title = "unit tests";
	child.progress = 37;
	reports.replace(child);
	assert appOf(reports.records, "test/unit") == "build";
	reports.replace(sample("test", "runner"));
	assert appOf(reports.records, "test/unit") == "runner";
	reports.replace(sample("test/unit", ""));
	assert reports.records[1].title == "";
	assert reports.records[1].progress == -1;
	reports.replace(sample("test", ""));
	assert appOf(reports.records, "test/unit") == "build";
}

test "clear removes a subtree, not a matching prefix, and root clear removes all" {
	const reports = ProgramReports.create();
	for (const id of ["", "test", "test/unit", "testing"]) {
		reports.replace(sample(id, ""));
	}
	reports.clear("test");
	assert reports.records.length == 2;
	assert reports.records[0].id == "";
	assert reports.records[1].id == "testing";
	reports.clear();
	assert reports.records.length == 0;
}

test "a new record past the limit removes the one updated longest ago" {
	const reports = ProgramReports.create();
	for (let i: int32 = 0; i < MAX_PROGRAM_REPORTS; i++) {
		reports.replace(sample(`${i}`, ""));
	}
	reports.replace(sample("0", "updated"));
	reports.replace(sample("overflow", ""));
	assert reports.records.length == MAX_PROGRAM_REPORTS;
	assert reports.error == "";
	const ids = reports.records.map((r: ProgramReport): string => r.id);
	assert ids.includes("0") && ids.includes("overflow") && !ids.includes("1");
	reports.clear("0");
	assert reports.records.length == reports.updatedAt.length;
}

test "settling at a prompt or exit keeps only done and error records" {
	const reports = ProgramReports.create();
	const states = [ProgramState.Idle, ProgramState.Working, ProgramState.Done,
		ProgramState.Blocked, ProgramState.Error];
	for (let i = 0; i < states.length; i++) {
		reports.replace({ ...sample(`${i}`, ""), state: states[i] });
	}
	reports.settle();
	assert reports.records.map((r: ProgramReport): string => r.id).join(",") == "2,4";
	const revision = reports.revision;
	reports.settle();
	assert reports.revision == revision;
}

test "a turn ends each time the root record leaves working, for any reason" {
	const reports = ProgramReports.create();
	let working = sample("", "claude-code");
	reports.replace(working);
	assert reports.turns == 0;
	let done = sample("", "claude-code");
	done.state = ProgramState.Done;
	reports.replace(done);
	assert reports.turns == 1;
	reports.replace(done);
	assert reports.turns == 1;
	reports.replace(working);
	reports.replace(sample("child", ""));
	reports.clear("child");
	assert reports.turns == 1;
	reports.settle();
	assert reports.turns == 2;
	reports.replace(working);
	reports.clear();
	assert reports.turns == 3;
	reports.clear();
	assert reports.turns == 3;
}

test "restore puts back a server's reports and ended turns, keeping the newest when over the cap" {
	const reports = ProgramReports.create();
	reports.replace(sample("stale", ""));
	const kept: ProgramReport[] = [];
	for (let i = 0; i < MAX_PROGRAM_REPORTS + 2; i++) { kept.push(sample(`${i}`, "")); }
	const before = reports.revision;
	reports.restore(kept, 7);
	assert reports.records.length == MAX_PROGRAM_REPORTS;
	assert reports.records[0].id == "2" && reports.records[MAX_PROGRAM_REPORTS - 1].id == `${MAX_PROGRAM_REPORTS + 1}`;
	assert !reports.records.some((r: ProgramReport): boolean => r.id == "stale");
	assert reports.turns == 7 && reports.revision > before;
	reports.replace(sample("new", ""));
	assert !reports.records.some((r: ProgramReport): boolean => r.id == "2"), "the oldest restored report is evicted first";
}

test "a replayed tail repeats counted turns once at most: only a turn running at the crash ends with it" {
	const working = sample("", "agent");
	const done: ProgramReport = { ...working, state: ProgramState.Done };
	const tail = [working, done, working, done];
	const counted = ProgramReports.create();
	counted.replayOver([done], 5);
	for (const r of tail) { counted.replace(r); }
	counted.endReplay();
	assert counted.turns == 5 && counted.records[0].state == ProgramState.Done;
	const running = ProgramReports.create();
	running.replayOver([working], 5);
	for (const r of tail) { running.replace(r); }
	running.endReplay();
	assert running.turns == 6;
	running.replace(working);
	running.replace(done);
	assert running.turns == 7, "a turn after the replay counts again";
	const silent = ProgramReports.create();
	silent.replayOver([working], 5);
	silent.endReplay();
	assert silent.turns == 5 && silent.records.length == 1;
}
