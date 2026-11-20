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
	revision: uint64;
	error: string;
}

export function create(this typeof ProgramReports): ProgramReports {
	return { records: [], revision: 0, error: "" };
}

export function clear(this reports: ProgramReports, id: string = ""): void {
	reports.records = reports.records.filter((r: ProgramReport): boolean =>
		id != "" && r.id != id && !r.id.startsWith(`${id}/`));
	reports.error = "";
	reports.revision += 1;
}

export function replace(this reports: ProgramReports, report: ProgramReport): void {
	const at = reports.records.findIndex((r: ProgramReport): boolean =>
		r.id == report.id);
	if (at < 0) {
		if (reports.records.length >= MAX_PROGRAM_REPORTS) {
			reports.error = `OSC 7501: more than ${MAX_PROGRAM_REPORTS} records`;
		} else {
			reports.records.push(report);
		}
	} else {
		reports.records[at] = report;
	}
	reports.revision += 1;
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

test "report storage is bounded and a rejected admission remains visible" {
	const reports = ProgramReports.create();
	for (let i: int32 = 0; i < MAX_PROGRAM_REPORTS; i++) {
		reports.replace(sample(`${i}`, ""));
	}
	reports.replace(sample("overflow", ""));
	assert reports.records.length == MAX_PROGRAM_REPORTS;
	assert reports.error.includes("OSC 7501");
	reports.replace(sample("0", "updated"));
	assert reports.records[0].app == "updated";
	reports.clear();
	assert reports.error == "";
}
