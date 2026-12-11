import { commandHelp } from "./cli";
import { AppCommandKind } from "./command";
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

test "parseTool routes running window commands and status before startup" {
	assert parsedTool(["do", "new_tab"]).kind.toString() == "Do";
	assert parsedTool(["status"]).kind.toString() == "Status";
}

test "running window tools preserve typed commands and an explicit process ID" {
	const tool = parsedTool([
		"do", "--window", "42", "focus_pane", "3", "2",
	]);
	assert tool.kind == ToolKind.Do;
	if (tool.kind == ToolKind.Do) {
		assert tool.window == 42;
		assert tool.command.kind == AppCommandKind.FocusPane;
		if (tool.command.kind == AppCommandKind.FocusPane) {
			assert (tool.command.pane.host as int32) == 3 &&
				(tool.command.pane.pane as int32) == 2;
		}
	}
	const status = parsedTool(["status", "--window", "2147483647"]);
	assert status.kind == ToolKind.Status;
	if (status.kind == ToolKind.Status) { assert status.window == 2147483647; }
	for (const name of ["do", "status"]) {
		assert parsedTool([name, "--help"]).kind == ToolKind.Help;
	}
}

test "a shot names one PATH and may choose its window" {
	const shot = parsedTool(["shot", "--window", "7", "out/window.png"]);
	assert shot.kind == ToolKind.Shot;
	if (shot.kind == ToolKind.Shot) { assert shot.path == "out/window.png" && shot.window == 7; }
	const any = parsedTool(["shot", "a.png"]);
	assert any.kind == ToolKind.Shot && any.window === null;
	for (const args of [["shot"], ["shot", "a.png", "b.png"], ["shot", "--window", "7"], ["shot", "-x"]]) {
		assert !parseTool(args).ok, args.join(" ");
	}
	assert toolHelp().includes("haro shot [--window PID] PATH");
}

test "running window tools reject bad process selectors and extra arguments" {
	for (const name of ["do", "status"]) {
		for (const pid of ["", "0", "-1", "2147483648", "2.5", "x", "--help"]) {
			assert !parseTool([name, "--window", pid]).ok, pid;
		}
		assert !parseTool([name, "--window"]).ok;
	}
	for (const args of [
		["do"], ["do", "--window", "2"], ["status", "extra"],
		["status", "--window", "2", "extra"], ["status", "--config", "x"],
		["do", "--window", "2", "--window", "3", "new_tab"],
	]) { assert !parseTool(args).ok; }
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
	for (const name of ["unknown", "Check", ""]) {
		for (const args of [[name], [name, "--config", "config.ms"]]) {
			const result = parseTool(args);
			assert !result.ok;
			if (!result.ok) {
				assert result.error.includes(`Unknown tool "${name}"`);
				assert result.error.includes("see haro --help");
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
	assert help.includes("haro do [--window PID] COMMAND [ARGUMENTS]");
	assert help.includes("haro status [--window PID]");
	assert help.includes("haro shot [--window PID] PATH");
}

test "toolHelp reuses the complete existing window command catalog once" {
	const catalog = commandHelp();
	const help = toolHelp();
	assert help.endsWith(catalog);
	assert help.split(catalog).length == 2;
}
