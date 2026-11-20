import { Vt, create, free, pendingReplies, takeEvents, writeText } from "./vt";
import { ProgramNeed, ProgramState, appOf } from "./programStatus";
import { wellFormed } from "./wellFormed";

test "native program reports advertise support and copy callback strings" {
	const made = Vt.create(40, 12);
	assert made.ok;
	if (!made.ok) { return; }
	const vt = made.value;
	try {
		vt.writeText("\x1b]7501;?\x07");
		assert wellFormed(vt.pendingReplies()).includes("states=idle,working");
		vt.writeText("\x1b]7501;state=blocked:kind=permission:progress=40:" +
			"id=a/b:app=terraform:title=UGxhbg==:msg=QXBwbHk/\x07");
		const reports = vt.effects.programs;
		assert reports.records.length == 1;
		assert reports.records[0].state == ProgramState.Blocked;
		assert reports.records[0].need == ProgramNeed.Permission;
		assert reports.records[0].title == "Plan";
		assert reports.records[0].message == "Apply?";
		vt.writeText("\x1b]7501;state=working:id=a/c:title=T3RoZXI=\x1b\\");
		assert reports.records.length == 2;
		assert reports.records[0].id == "a/b";
		assert reports.records[0].app == "terraform";
		assert reports.records[0].title == "Plan";
		assert reports.records[0].message == "Apply?";
		assert vt.takeEvents().metadataChanged;
	} finally { vt.free(); }
}

test "native report replacement, inherited app, subtree clear, and a prompt keeping only finished records" {
	const made = Vt.create(40, 12);
	assert made.ok;
	if (!made.ok) { return; }
	const vt = made.value;
	try {
		vt.writeText("\x1b]7501;state=working:app=pi\x07");
		vt.writeText("\x1b]7501;state=working:id=task:progress=12\x07");
		vt.writeText("\x1b]7501;state=done:id=task\x07");
		assert vt.effects.programs.records[1].progress == -1;
		assert appOf(vt.effects.programs.records, "task") == "pi";
		vt.writeText("\x1b]7501;state=working:id=task/sub\x07");
		vt.writeText("\x1b]7501;state=clear:id=task\x07");
		assert vt.effects.programs.records.length == 1;
		vt.writeText("\x1b]7501;state=done:id=fin\x07");
		vt.writeText("\x1b]7501;state=blocked:id=ask\x07");
		const revision = vt.effects.directoryRevision;
		vt.writeText("\x1b]133;A\x07$ ");
		assert vt.effects.programs.records.map((r): string => r.id).join(",") == "fin";
		assert vt.effects.directoryRevision > revision;
		assert vt.takeEvents().metadataChanged;
	} finally { vt.free(); }
}

test "invalid status text never becomes an agent record" {
	const made = Vt.create(40, 12);
	assert made.ok;
	if (!made.ok) { return; }
	const vt = made.value;
	try {
		vt.writeText("\x1b]7501;state=unknown:app=pi\x07");
		assert vt.effects.programs.records.length == 0;
		assert vt.effects.programs.error == "";
	} finally { vt.free(); }
}
