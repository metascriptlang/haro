import { ProgramState } from "../../../../vt/programStatus";
import {
	AgentAges,
	FORGET_MS,
	MINUTE_MS,
	agesText,
	duration,
	readAges,
	trackAges,
} from "./agentAges";
import { agentRows } from "./rows";
import { agent, host, pane, tab } from "./sidebarTestSupport";

function keysOf(ages: AgentAges): string {
	return [...ages.keys()].join(",");
}

test "an agent's age counts since its last change of state, with done the same as idle" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [agent(1, ProgramState.Working, "haro")];
	let remote = host(1, "build", [tab(1, false, [])]);
	remote.agents = [agent(1, ProgramState.Idle, "haro")];
	const ages = readAges(null);
	assert trackAges(ages, [local, remote], 1000);
	assert keysOf(ages) == "/1/,build/1/", keysOf(ages);
	assert !trackAges(ages, [local, remote], 5000);
	local.agents = [agent(1, ProgramState.Blocked, "haro")];
	remote.agents = [agent(1, ProgramState.Done, "haro")];
	assert trackAges(ages, [local, remote], 9000);
	const rows = agentRows([local, remote], ages);
	assert rows[1].since == 9000 && rows[2].since == 1000;
	const back = readAges(agesText(ages));
	assert keysOf(back) == keysOf(ages) && back.get("/1/")?.since == 9000 &&
		back.get("/1/")?.state == ProgramState.Blocked &&
		back.get("build/1/")?.state == ProgramState.Idle;
}

test "a gone agent's age is forgotten after thirty days, a listed one never" {
	let local = host(0, "local", [tab(1, true, [pane(1, "zsh", true)])]);
	local.agents = [
		agent(1, ProgramState.Working, ""),
		agent(2, ProgramState.Working, ""),
	];
	const ages = readAges(null);
	assert trackAges(ages, [local], 0);
	local.agents = [agent(2, ProgramState.Idle, "")];
	assert trackAges(ages, [local], FORGET_MS);
	assert ages.size == 2;
	local.agents = [agent(2, ProgramState.Working, "")];
	assert trackAges(ages, [local], FORGET_MS + 1);
	assert keysOf(ages) == "/2/", keysOf(ages);
}

test "an age reads in minutes, hours and days as the reference rounds them" {
	assert duration(59999) == "<1m";
	assert duration(MINUTE_MS * 5) == "5m";
	assert duration(MINUTE_MS * 60 * 7 + 1) == "7h";
	assert duration(MINUTE_MS * 60 * 49) == "2d";
}
