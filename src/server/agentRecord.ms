import { OLDEST_PROTOCOL } from "./protocol";

const RESUME_PROTOCOL: uint32 = 16;

struct Recorded {
	agent: string;
	resume: string;
	last: string;
}

const RECORDED: Recorded[] = [
	{
		agent: "claude",
		resume: "claude {args} --resume {id}",
		last: "claude {args} --continue",
	},
	{
		agent: "codex",
		resume: "codex resume {args} {id}",
		last: "codex resume {args} --last",
	},
	{
		agent: "agy",
		resume: "agy {args} --conversation {id}",
		last: "agy {args} --continue",
	},
	{
		agent: "opencode",
		resume: "opencode {args} --session {id}",
		last: "opencode {args} --continue",
	},
	{
		agent: "pi",
		resume: "pi {args} --session {id}",
		last: "pi {args} --continue",
	},
];

// A client or a kept workspace older than protocol 16 names an agent and leaves
// its command to the server. Null for an agent no such version recorded.
export function recordedCommand(
	agent: string,
	session: string,
	args: string,
): string[] | null {
	const found = RECORDED.find((r: Recorded): boolean => r.agent == agent);
	if (found === undefined) { return null; }
	const template = session != "" ? found.resume : found.last;
	return template
		.replace("{args}", args)
		.replace("{id}", session)
		.split(" ")
		.filter((word: string): boolean => word != "");
}

test "an older record becomes the command its server typed" {
	const line = (agent: string, session: string, args: string): string =>
		recordedCommand(agent, session, args)?.join(" ") ?? "none";
	assert line("claude", "a892c9d7-1e99", "--model opus") ==
		"claude --model opus --resume a892c9d7-1e99";
	assert line("claude", "", "") == "claude --continue";
	assert line("codex", "s1", "") == "codex resume s1";
	assert line("codex", "", "-m o5") == "codex resume -m o5 --last";
	assert line("agy", "s1", "") == "agy --conversation s1";
	assert line("opencode", "s1", "") == "opencode --session s1";
	assert line("pi", "", "") == "pi --continue";
	assert line("vim", "", "") == "none";
}

test "agentRecord.ms goes once no peer older than protocol 16 is spoken to" {
	assert OLDEST_PROTOCOL < RESUME_PROTOCOL, "delete agentRecord.ms and its callers";
}
