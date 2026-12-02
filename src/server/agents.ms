import { PaneId } from "../workspace/tree";

export struct AgentRecord {
	pane: PaneId;
	agent: string;
	session: string;
	args: string;
}

struct Resumable {
	agent: string;
	resume: string;
	last: string;
	oneShot: string[];
	drop: string[];
	values: string[];
}

const RESUMABLE: Resumable[] = [
	{
		agent: "claude", resume: "claude {args} --resume {id}", last: "claude {args} --continue",
		oneShot: ["-p", "--print"],
		drop: ["--resume", "-r", "--continue", "-c", "--session-id", "--fork-session", "--from-pr"],
		values: ["--model", "--permission-mode", "--effort", "--agent", "--settings", "--add-dir", "--mcp-config", "--fallback-model"],
	},
	{
		agent: "codex", resume: "codex resume {args} {id}", last: "codex resume {args} --last",
		oneShot: [], drop: ["resume", "--last"], values: ["--model", "-m", "--profile", "-p", "--sandbox", "-s", "--cd", "-C"],
	},
	{
		agent: "agy", resume: "agy {args} --conversation {id}", last: "agy {args} --continue",
		oneShot: ["-p", "--print", "--prompt"], drop: ["-c", "--continue", "--conversation"],
		values: ["--model", "--mode", "--effort", "--agent", "--project", "--settings", "--add-dir", "--log-file"],
	},
	{
		agent: "opencode", resume: "opencode {args} --session {id}", last: "opencode {args} --continue",
		oneShot: ["run"], drop: ["--session", "-s", "--continue", "-c"], values: ["--model", "-m", "--agent"],
	},
	{
		agent: "pi", resume: "pi {args} --session {id}", last: "pi {args} --continue",
		oneShot: ["-p", "--print"], drop: ["--session", "--continue", "-c", "--resume", "-r"],
		values: ["--model", "--provider", "--thinking"],
	},
];

const SHELLS: string[] = [
	"bash", "zsh", "fish", "sh", "dash", "nu", "ksh", "tcsh",
	"pwsh", "pwsh.exe", "powershell", "powershell.exe", "cmd", "cmd.exe", "bash.exe", "nu.exe",
];

export function knownAgent(agent: string): boolean {
	return RESUMABLE.some((r: Resumable): boolean => r.agent == agent);
}

function idChar(c: int32): boolean {
	return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 45 || c == 95;
}

function argChar(c: int32): boolean {
	return idChar(c) || c == 46 || c == 58 || c == 47 || c == 92 || c == 61 || c == 32;
}

function every(text: string, allowed: (c: int32) => boolean): boolean {
	for (let i = 0; i < text.length; i++) {
		if (!allowed(text.charCodeAt(i))) { return false; }
	}
	return true;
}

export function resumableAgents(): string[] {
	return RESUMABLE.map((r: Resumable): string => r.agent);
}

export function recordRefusal(agent: string, session: string, args: string): string {
	if (!knownAgent(agent)) {
		return `${agent} is not an agent Haro resumes: one of ${RESUMABLE.map((r: Resumable): string => r.agent).join(", ")}`;
	}
	if (!every(session, idChar)) { return "a session id holds only letters, digits, - and _"; }
	if (!every(args, argChar)) { return "the flags hold only letters, digits, spaces and - _ . : / \\ ="; }
	return "";
}

export function resumeCommand(r: AgentRecord): string | null {
	if (recordRefusal(r.agent, r.session, r.args) != "") { return null; }
	const found = RESUMABLE.find((x: Resumable): boolean => x.agent == r.agent);
	if (found === undefined) { return null; }
	const template = r.session != "" ? found.resume : found.last;
	const filled = template.replace("{args}", r.args.trim()).replace("{id}", r.session);
	return filled.split(" ").filter((w: string): boolean => w != "").join(" ");
}

export function flagsOf(agent: string, argv: string[]): string | null {
	const found = RESUMABLE.find((x: Resumable): boolean => x.agent == agent);
	if (found === undefined) { return null; }
	const keep: string[] = [];
	let i = 0;
	while (i < argv.length) {
		const word = argv[i];
		i += 1;
		const name = word.includes("=") ? word.slice(0, word.indexOf("=")) : word;
		if (found.oneShot.includes(name)) { return null; }
		if (found.drop.includes(name)) {
			if (!word.includes("=") && i < argv.length && !argv[i].startsWith("-")) { i += 1; }
			continue;
		}
		if (!word.startsWith("-")) { continue; }
		if (found.values.includes(word) && i < argv.length) {
			const value = argv[i];
			i += 1;
			if (every(value, argChar) && !value.includes(" ")) {
				keep.push(word);
				keep.push(value);
			}
			continue;
		}
		if (every(word, argChar) && !word.includes(" ")) { keep.push(word); }
	}
	return keep.join(" ");
}

export function agentArgv(agent: string, foreground: string[]): string[] | null {
	for (let i = 0; i < foreground.length; i++) {
		const word = foreground[i];
		const name = word.slice(word.lastIndexOf("/") + 1);
		if (name == agent || (agent == "claude" && word.includes("/@anthropic-ai/claude-code/"))) {
			return foreground.slice(i + 1);
		}
	}
	return null;
}

export enum HookAction {
	Record,
	Clear,
	Skip,
}

export struct HookRecord {
	action: HookAction;
	session: string;
}

function stringField(json: string, key: string): string {
	const at = json.indexOf(`"${key}"`);
	if (at < 0) { return ""; }
	let i = at + key.length + 2;
	while (i < json.length && (json[i] == " " || json[i] == "\t" || json[i] == "\n" || json[i] == "\r")) { i += 1; }
	if (i >= json.length || json[i] != ":") { return ""; }
	i += 1;
	while (i < json.length && (json[i] == " " || json[i] == "\t" || json[i] == "\n" || json[i] == "\r")) { i += 1; }
	if (i >= json.length || json[i] != "\"") { return ""; }
	const end = json.indexOf("\"", i + 1);
	return end < 0 ? "" : json.slice(i + 1, end);
}

export function hookRecord(json: string): HookRecord {
	if (stringField(json, "agent_id") != "") { return { action: HookAction.Skip, session: "" }; }
	let session = stringField(json, "session_id");
	if (session == "") { session = stringField(json, "sessionId"); }
	if (session == "") { session = stringField(json, "conversationId"); }
	if (session == "" || !every(session, idChar)) { return { action: HookAction.Skip, session: "" }; }
	if (stringField(json, "hook_event_name") == "SessionEnd") {
		const reason = stringField(json, "reason");
		const byPerson = reason == "prompt_input_exit" || reason == "logout";
		return { action: byPerson ? HookAction.Clear : HookAction.Skip, session: session };
	}
	return { action: HookAction.Record, session: session };
}

export function programName(foreground: string[]): string {
	if (foreground.length == 0) { return ""; }
	const first = foreground[0];
	const name = first.slice(first.lastIndexOf("/") + 1);
	return name.startsWith("-") ? name.slice(1) : name;
}

export function runsShell(foreground: string[]): boolean {
	return SHELLS.includes(programName(foreground));
}

test "a record types its agent's resume command, or the last session without an id" {
	const pane = 3 as PaneId;
	assert resumeCommand({ pane: pane, agent: "claude", session: "a892c9d7-1e99", args: "--model opus" }) ==
		"claude --model opus --resume a892c9d7-1e99";
	assert resumeCommand({ pane: pane, agent: "pi", session: "", args: "" }) == "pi --continue";
	assert resumeCommand({ pane: pane, agent: "codex", session: "s1", args: "" }) == "codex resume s1";
}

test "a record with an unknown agent or unsafe text types nothing" {
	const pane = 3 as PaneId;
	assert resumeCommand({ pane: pane, agent: "rm", session: "x", args: "" }) === null;
	assert resumeCommand({ pane: pane, agent: "claude", session: "x; rm -rf ~", args: "" }) === null;
	assert resumeCommand({ pane: pane, agent: "claude", session: "x", args: "--model $(id)" }) === null;
	assert recordRefusal("claude", "abc", "--model opus") == "";
	assert recordRefusal("vim", "", "").startsWith("vim is not an agent");
}

test "an agent's flags are kept without its session flags, its prompt or unsafe values" {
	assert flagsOf("claude", ["--model", "opus", "--resume", "abc", "fix the bug", "--dangerously-skip-permissions"]) ==
		"--model opus --dangerously-skip-permissions";
	assert flagsOf("claude", ["-p", "say hi"]) === null;
	assert flagsOf("claude", ["--settings", "$(id)", "-c"]) == "";
	assert flagsOf("pi", ["--model", "sonnet", "--session=old"]) == "--model sonnet";
	assert flagsOf("vim", []) === null;
	assert agentArgv("claude", ["node", "/opt/lib/node_modules/@anthropic-ai/claude-code/cli.js", "--model", "opus"])?.join(" ") ==
		"--model opus";
	assert agentArgv("pi", ["/usr/local/bin/pi", "--model", "x"])?.join(" ") == "--model x";
	assert agentArgv("pi", ["-zsh"]) === null;
}

test "only a shell in the foreground takes a resume" {
	assert runsShell(["-zsh"]) && runsShell(["/bin/bash", "-l"]) && runsShell(["fish"]);
	assert !runsShell(["claude", "--resume", "x"]) && !runsShell([]) && !runsShell(["nvim"]);
	assert programName(["-zsh"]) == "zsh" && programName(["/opt/homebrew/bin/nvim", "notes.md"]) == "nvim" &&
		programName([]) == "";
}

test "a session hook records its session, a person's exit clears it, and a sub-agent or a shutdown is skipped" {
	const start = hookRecord(`{"session_id": "a1-b2", "hook_event_name":"SessionStart","source":"startup"}`);
	assert start.action == HookAction.Record && start.session == "a1-b2";
	assert hookRecord(`{"session_id":"a1","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}`).action == HookAction.Clear;
	assert hookRecord(`{"session_id":"a1","hook_event_name":"SessionEnd","reason":"other"}`).action == HookAction.Skip;
	assert hookRecord(`{"session_id":"a1","agent_id":"sub","hook_event_name":"SessionStart"}`).action == HookAction.Skip;
	assert hookRecord(`{"session_id":"a;b"}`).action == HookAction.Skip;
	assert hookRecord(`{"sessionId":"p-1"}`).session == "p-1";
}
