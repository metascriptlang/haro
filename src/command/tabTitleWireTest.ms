import { AppCommandKind } from "./command";
import { readWindowRequest, WindowRequestKind } from "./windowWire";

function request(command: string): string {
	return `{"kind":"Run","command":${command}}`;
}

test "tab title commands preserve their explicit host and target" {
	const read = readWindowRequest(request(
		'{"kind":"SetTabTitle","tab":{"host":7,"tab":3},"title":"Compile"}',
	));
	assert read.ok;
	if (!read.ok || read.value.kind != WindowRequestKind.Run) { return; }
	const c = read.value.command;
	assert c.kind == AppCommandKind.SetTabTitle;
	if (c.kind == AppCommandKind.SetTabTitle) {
		assert (c.tab.host as int32) == 7 && (c.tab.tab as int32) == 3;
		assert c.title == "Compile";
	}
	assert readWindowRequest(request(
		'{"kind":"SetTabTitle","tab":{"host":0,"tab":1},"title":null}',
	)).ok;
}

test "tab rename entry and submission reject invalid owners and titles" {
	for (const kind of ["BeginTabRename", "SetTabTitle"]) {
		for (const target of ['{"host":-1,"tab":1}', '{"host":0,"tab":0}']) {
			assert !readWindowRequest(request(
				`{"kind":"${kind}","tab":${target},"title":"work"}`,
			)).ok;
		}
	}
	assert !readWindowRequest(request(
		'{"kind":"SetTabTitle","tab":{"host":0,"tab":1},"title":9}',
	)).ok;
}
