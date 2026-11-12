import { commandHelp } from "./cli";
import { ToolInvocation, ToolKind, parseTool, toolHelp } from "./frontDoor";

function parsedTool(args: string[]): ToolInvocation {
	const result = parseTool(args);
	if (!result.ok) { throw new Error(result.error); }
	if (result.value === null) { throw new Error("Expected a tool invocation"); }
	return result.value;
}

test "parseTool recognizes each top level help spelling" {
	for (const name of ["--help", "-h", "help"]) {
		assert parsedTool([name]).kind == ToolKind.Help;
	}
}

test "parseTool recognizes commands without arguments" {
	assert parsedTool(["commands"]).kind == ToolKind.Commands;
}

test "parseTool recognizes check with the default config" {
	const tool = parsedTool(["check"]);
	assert tool.kind == ToolKind.Check;
	if (tool.kind == ToolKind.Check) { assert tool.file === null; }
}

test "parseTool preserves an explicit check config path without normalization" {
	for (const file of [
		"config.ms", "config with spaces.ms", "配置.ms", "./-config.ms",
		"help", "commands", "check",
	]) {
		const args = ["check", "--config", file];
		const tool = parsedTool(args);
		assert tool.kind == ToolKind.Check;
		if (tool.kind == ToolKind.Check) { assert tool.file == file; }
		assert args.length == 3;
		assert args[0] == "check";
		assert args[1] == "--config";
		assert args[2] == file;
	}
}

test "parseTool recognizes check help instead of a config check" {
	assert parsedTool(["check", "--help"]).kind == ToolKind.Help;
}

test "parseTool rejects extra arguments on help and commands" {
	for (const name of ["--help", "-h", "help", "commands"]) {
		for (const extra of ["extra", "--help", "--config", ""]) {
			const result = parseTool([name, extra]);
			assert !result.ok;
			if (!result.ok) {
				assert result.error.includes(name);
				assert result.error.includes("takes no arguments");
			}
		}
	}
}

test "parseTool rejects check config paths that are missing empty or options" {
	const cases: string[][] = [
		["check", "--config"],
		["check", "--config", ""],
		["check", "--config", "--help"],
		["check", "--config", "--config"],
		["check", "--config", "--unknown"],
		["check", "--config", "-h"],
	];
	for (const args of cases) {
		const result = parseTool(args);
		assert !result.ok;
		if (!result.ok) {
			assert result.error.includes("--config");
			assert result.error.includes("requires a nonempty PATH");
		}
	}
}

test "parseTool rejects duplicate config options with or without a path" {
	for (const tail of [[], ["other.ms"], [""]]) {
		const result = parseTool([
			"check", "--config", "config.ms", "--config", ...tail,
		]);
		assert !result.ok;
		if (!result.ok) { assert result.error.includes("only once"); }
	}
}

test "parseTool rejects unsupported check options and trailing arguments" {
	const cases: string[][] = [
		["check", "config.ms"],
		["check", "-h"],
		["check", "help"],
		["check", "--unknown"],
		["check", "--config=config.ms"],
		["check", "--"],
		["check", "--config", "config.ms", "extra"],
		["check", "--config", "config.ms", "--help"],
		["check", "--help", "extra"],
		["check", "--help", "--config", "config.ms"],
		["check", "--config", "config.ms", ""],
	];
	for (const args of cases) {
		const result = parseTool(args);
		assert !result.ok;
		if (!result.ok) {
			assert result.error.includes("check:");
			assert result.error.includes("expected check [--config PATH]");
		}
	}
}

test "parseTool passes empty argv and existing window flags through" {
	const cases: string[][] = [
		[], ["--stats"], ["--config", "config.ms"],
		["--connect", "host"], ["--shell", "shell"],
		["--replay", "session"], ["--smoke"], ["--smoke-panes"],
		["--typing"], ["--flood"], ["--smoke-attach"], ["--smoke-hosts"],
		["--config", "config.ms", "--stats"], ["--unknown"], ["-x"],
	];
	for (const args of cases) {
		const result = parseTool(args);
		assert result.ok;
		if (result.ok) { assert result.value === null; }
	}
}

test "parseTool does not route window flag values or later words as tools" {
	for (const flag of ["--config", "--shell", "--connect", "--replay"]) {
		for (const verb of ["help", "--help", "-h", "commands", "check"]) {
			const result = parseTool([flag, verb]);
			assert result.ok;
			if (result.ok) { assert result.value === null; }
		}
	}
	const later = parseTool(["--stats", "commands"]);
	assert later.ok;
	if (later.ok) { assert later.value === null; }
}

test "parseTool rejects unknown bare first words and unimplemented tools" {
	for (const name of ["do", "status", "shot", "unknown", "Check", ""]) {
		for (const args of [[name], [name, "--config", "config.ms"]]) {
			const result = parseTool(args);
			assert !result.ok;
			if (!result.ok) {
				assert result.error.includes(`Unknown tool "${name}"`);
				assert result.error.includes("help, commands, or check");
			}
		}
	}
}

test "toolHelp describes only implemented tools and current check scope" {
	const help = toolHelp();
	assert help.includes("haro --help | -h | help\n");
	assert help.includes("haro commands\n");
	assert help.includes("haro check [--config PATH]\n");
	assert help.includes("haro check --help\n");
	assert help.includes("Type-check and evaluate the current config");
	assert help.includes("without opening a window or starting a shell");
	assert help.includes("Config top-level code executes");
	assert help.includes("normal settings are validated");
	assert help.includes("not cached or last-good config");
	assert help.includes("omission uses the default");
	for (const name of ["do", "status", "shot"]) {
		assert !help.includes(`haro ${name}`);
	}
}

test "toolHelp reuses the complete existing window command catalog once" {
	const catalog = commandHelp();
	const help = toolHelp();
	assert help.endsWith(catalog);
	assert help.split(catalog).length == 2;
}
