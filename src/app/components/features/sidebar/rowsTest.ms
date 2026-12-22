import { ProgramState } from "../../../../vt/programStatus";
import { readAges } from "./agentAges";
import { RowKind, RowRole, SidebarRow, agentRows, sessionRows } from "./rows";
import { agent, host, pane, tab } from "./sidebarTestSupport";

test "each machine heads its own Sessions" {
	const hosts = [
		host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]),
		host(1, "remote", [tab(1, false, [])]),
	];
	const rows = sessionRows(hosts);
	const text = rows.map((r: SidebarRow): string =>
		`${r.kind as int32}:${r.text}:${r.detail}`);
	assert text.join(",") ==
		"0:This computer:,1:Session 1:main,0:remote:,1:Session 1:main",
		text.join(",");
	assert rows[1].role == RowRole.Selected && rows[3].role == RowRole.Normal;
	assert rows[1].key != rows[3].key;
}

test "session labels stay whole for proportional renderer ellipsis" {
	let machine = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	machine.sessions[0].name = "a deliberately long workspace checkout folder";
	assert sessionRows([machine])[1].text == machine.sessions[0].name;
}

test "an offline machine dims its Sessions and names its state" {
	let down = host(0, "local", [tab(1, true, [])]);
	down.live = false;
	down.state = "offline";
	const rows = sessionRows([down]);
	assert rows.length == 2 && !rows[0].live && rows[0].detail == "offline";
	assert rows[1].role == RowRole.Dim && rows[1].detail == "";
	assert agentRows([down], readAges(null)).length == 0;
}

test "each repository is one heading, in the order of its first Agent, over its Agents in pane order" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [agent(1, ProgramState.Working, "haro"),
		agent(2, ProgramState.Blocked, "neon"), agent(3, ProgramState.Done, "haro"),
		agent(4, ProgramState.Idle, "")];
	let remote = host(1, "build", [tab(1, false, [])]);
	remote.agents = [agent(5, ProgramState.Working, "neon")];
	const rows = agentRows([local, remote], readAges(null));
	const text = rows.map((r: SidebarRow): string => `${r.text}|${r.detail}`);
	assert text.join(",") ==
		"haro|,task 1|,task 3|,neon|,task 2|,task 5|build,other|,task 4|",
		text.join(",");
	const keys = rows.map((r: SidebarRow): string => r.key);
	for (let i = 0; i < keys.length; i++) { assert keys.indexOf(keys[i]) == i; }
	const titles = rows
		.filter((r: SidebarRow): boolean => r.kind == RowKind.Agent)
		.map((r: SidebarRow): string => r.text);
	assert titles.join(",") == "task 1,task 3,task 2,task 5,task 4",
		titles.join(",");
	assert rows[0].kind == RowKind.Group && rows[1].kind == RowKind.Agent;
	assert rows[4].state == ProgramState.Blocked;
	assert agentRows([host(0, "local", [])], readAges(null)).length == 0;
}
