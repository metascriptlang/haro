export struct Program {
	name: string;
	shell: boolean;
	agent: boolean;
}

struct Agent {
	key: string;
	name: string;
	also: string[];
}

const AGENTS: Agent[] = [
	{ key: "claude", name: "Claude Code", also: ["claude-code"] },
	{ key: "codex", name: "Codex", also: [] },
	{ key: "pi", name: "Pi", also: [] },
	{ key: "opencode", name: "OpenCode", also: [] },
	{ key: "cursor", name: "Cursor", also: ["cursor-agent"] },
	{ key: "copilot", name: "Copilot", also: ["github-copilot"] },
	{ key: "gemini", name: "Gemini", also: [] },
	{ key: "amp", name: "Amp", also: [] },
	{ key: "goose", name: "goose", also: [] },
	{ key: "crush", name: "Crush", also: [] },
	{ key: "kiro", name: "Kiro", also: ["kiro-cli"] },
	{ key: "qwen", name: "Qwen Code", also: [] },
];

const SHELLS: string[] = [
	"zsh", "bash", "fish", "sh", "dash", "nu", "pwsh", "powershell", "cmd",
	"elvish", "xonsh", "tcsh", "csh", "ksh",
];

const PANE_KEY_EDITORS: string[] = ["vi", "vim", "nvim", "view", "vimdiff"];

const INTERPRETERS: string[] = [
	"node", "bun", "bunx", "deno", "python", "python3", "npx", "pnpm", "yarn",
	"uv", "uvx", "ruby", "bundle", "env", "sudo", "nice", "time", "nodemon",
];

const SCRIPT_SUFFIXES: string[] = [".js", ".mjs", ".cjs", ".ts", ".py", ".rb"];

const UNKNOWN: Program = { name: "", shell: false, agent: false };

function base(path: string): string {
	const slash = Math.max(path.lastIndexOf("/"), path.lastIndexOf("\\"));
	let name = path.slice(slash + 1, path.length);
	if (name.startsWith("-")) { name = name.slice(1, name.length); }
	const lower = name.toLowerCase();
	return lower.endsWith(".exe") ? name.slice(0, name.length - 4) : name;
}

function agentNamed(name: string): Agent | null {
	const lower = name.toLowerCase();
	return AGENTS.find((a: Agent): boolean =>
		a.key == lower || a.also.includes(lower));
}

function agent(found: Agent): Program {
	return { name: found.name, shell: false, agent: true };
}

function scriptStem(arg: string): string {
	const name = base(arg);
	for (const suffix of SCRIPT_SUFFIXES) {
		if (name.endsWith(suffix)) {
			return name.slice(0, name.length - suffix.length);
		}
	}
	return name;
}

export function programOf(app: string, argv: string[]): Program {
	if (app != "") {
		const named = agentNamed(app);
		return named !== null
			? agent(named)
			: { name: app, shell: false, agent: true };
	}
	if (argv.length == 0) { return UNKNOWN; }
	const first = base(argv[0]);
	if (INTERPRETERS.includes(first.toLowerCase())) {
		for (const arg of argv.slice(1, argv.length)) {
			if (arg.startsWith("-")) { continue; }
			const named = agentNamed(scriptStem(arg));
			if (named !== null) { return agent(named); }
		}
	}
	const named = agentNamed(first);
	if (named !== null) { return agent(named); }
	if (SHELLS.includes(first.toLowerCase())) {
		return { name: first, shell: true, agent: false };
	}
	return { name: first, shell: false, agent: false };
}

export function takesPaneKeys(argv: string[]): boolean {
	return argv.length > 0 && PANE_KEY_EDITORS.includes(base(argv[0]).toLowerCase());
}

export function paneLabel(program: Program, title: string): string {
	if (program.agent || program.shell) { return program.name; }
	if (title.trim() != "") { return title.trim(); }
	return program.name != "" ? program.name : "shell";
}

test "a shell shows its own name whatever title it sets" {
	const zsh = programOf("", ["-zsh"]);
	assert zsh.shell && zsh.name == "zsh";
	assert paneLabel(zsh, "le@Clouds-Macbook-Pro-2") == "zsh";
	assert programOf("", ["/bin/bash", "--login"]).name == "bash";
	assert programOf("", ["C:\\Windows\\System32\\pwsh.exe"]).name == "pwsh";
}

test "an agent is named by its report first, then by its command line" {
	assert paneLabel(programOf("claude-code", ["-zsh"]), "") == "Claude Code";
	assert programOf("", ["claude", "--resume"]).name == "Claude Code";
	const codex = programOf("",
		["node", "/usr/lib/node_modules/@openai/codex/bin/codex.js", "--yolo"]);
	assert codex.agent && codex.name == "Codex";
	assert programOf("", ["node", "--no-warnings", "/opt/bin/pi"]).name == "Pi";
	assert programOf("mystery-bot", []).name == "mystery-bot";
}

test "another program shows its title, else its name, else shell" {
	const vim = programOf("", ["vim", "notes.md"]);
	assert !vim.agent && !vim.shell;
	assert paneLabel(vim, "notes.md (~/work) - VIM") == "notes.md (~/work) - VIM";
	assert paneLabel(vim, "  ") == "vim";
	assert paneLabel(programOf("", []), "") == "shell";
	assert paneLabel(programOf("", []), "user@host") == "user@host";
}

test "an editor with windows of its own takes the pane keys by name or path, a shell or another program does not" {
	assert takesPaneKeys(["nvim"]);
	assert takesPaneKeys(["/opt/homebrew/bin/nvim", "notes.md"]);
	assert takesPaneKeys(["vim"]) && takesPaneKeys(["NVIM"]);
	assert !takesPaneKeys(["-zsh"]) && !takesPaneKeys(["less", "nvim"]) && !takesPaneKeys([]);
}
