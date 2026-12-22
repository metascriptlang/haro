import { commandHelp, parseDo } from "./cli";
import { AppCommand } from "./command";

export enum ToolKind {
	Help,
	Commands,
	Check,
	Do,
	Status,
	Shot,
}

export struct ToolInvocation = match (kind: ToolKind) {
	ToolKind.Help => {},
	ToolKind.Commands => {},
	ToolKind.Check => { file: string | null },
	ToolKind.Do => { command: AppCommand, window: int32 | null },
	ToolKind.Status => { window: int32 | null },
	ToolKind.Shot => { path: string, window: int32 | null },
};

function parseCheck(args: string[]): Result<ToolInvocation | null, string> {
	if (args.length == 2 && args[1] == "--help") {
		return Result.ok({ kind: ToolKind.Help });
	}
	let file: string | null = null;
	for (let i: int32 = 1; i < args.length; i++) {
		const arg = args[i];
		if (arg != "--config") {
			return Result.err(`check: unexpected argument "${arg}"; ` +
				"expected check [--config PATH] or check --help");
		}
		if (file !== null) {
			return Result.err("check: --config may be supplied only once");
		}
		if (i + 1 >= args.length || args[i + 1].length == 0 ||
			args[i + 1].startsWith("-")) {
			return Result.err("check: --config requires a nonempty PATH");
		}
		file = args[i + 1];
		i++;
	}
	return Result.ok({ kind: ToolKind.Check, file });
}

function processIdOf(text: string): Result<int32, string> {
	if (text == "") {
		return Result.err("--window requires a positive process ID");
	}
	for (let i: int32 = 0; i < text.length; i++) {
		const digit = text.charCodeAt(i) - "0".code;
		if (digit < 0 || digit > 9) {
			return Result.err("--window requires a positive process ID");
		}
	}
	const value = parseFloat(text);
	if (value < 1 || value > 2147483647) {
		return Result.err("--window process ID is outside int32");
	}
	return Result.ok(value as int32);
}

function parseWindowTool(args: string[]): Result<ToolInvocation | null, string> {
	if (args.length == 2 && args[1] == "--help") {
		return Result.ok({ kind: ToolKind.Help });
	}
	let window: int32 | null = null;
	let at: int32 = 1;
	if (args.length > 1 && args[1] == "--window") {
		window = try processIdOf(args.length < 3 ? "" : args[2]);
		at = 3;
	}
	const rest = args.slice(at);
	match (args[0]) {
		"status" => {
			if (rest.length != 0) {
				return Result.err("expected status [--window PID]");
			}
			return Result.ok({ kind: ToolKind.Status, window });
		},
		"shot" => {
			if (rest.length != 1 || rest[0] == "" || rest[0].startsWith("-")) {
				return Result.err("expected shot [--window PID] PATH");
			}
			return Result.ok({ kind: ToolKind.Shot, path: rest[0], window });
		},
		_ => {
			const command = try parseDo(rest);
			return Result.ok({ kind: ToolKind.Do, command, window });
		},
	}
}

export function parseTool(
	args: string[],
): Result<ToolInvocation | null, string> {
	if (args.length == 0) { return Result.ok(null); }
	const name = args[0];
	match (name) {
		"--help" | "-h" | "help" => {
			if (args.length != 1) {
				return Result.err(`"${name}" takes no arguments`);
			}
			return Result.ok({ kind: ToolKind.Help });
		},
		"commands" => {
			if (args.length != 1) {
				return Result.err("commands takes no arguments");
			}
			return Result.ok({ kind: ToolKind.Commands });
		},
		"check" => { return parseCheck(args); },
		"do" | "status" | "shot" => { return parseWindowTool(args); },
		_ => {
			if (name.startsWith("-")) { return Result.ok(null); }
			return Result.err(`Unknown tool "${name}"; ` +
				"expected help, commands, check, do, status, or shot (see haro --help)");
		},
	}
}

export function toolHelp(): string {
	return "Usage: haro [window options]\n" +
		"       haro --help | -h | help\n" +
		"       haro commands\n" +
		"       haro check [--config PATH]\n" +
		"       haro check --help\n" +
		"       haro do [--window PID] COMMAND [ARGUMENTS]\n" +
		"       haro status [--window PID]\n" +
		"       haro shot [--window PID] PATH\n\n" +
		"help: Show this help and the window command catalog.\n" +
		"commands: List the window command catalog, without applying it.\n" +
		"check: Type-check and evaluate the current config without opening " +
		"a window or starting a shell.\n" +
		"Config top-level code executes; normal settings are validated.\n" +
		"Uses a fresh load, not cached or last-good config.\n" +
		"--config PATH selects a config file; omission uses the default.\n" +
		"do: Queue a typed command in a running window, not a new one.\n" +
		"Acceptance does not wait for shell/server effects to settle.\n" +
		"status: Print the running window's read-only state as JSON.\n" +
		"shot: Write the running window's next drawn frame to PATH as a PNG.\n" +
		"Omit --window only when exactly one window answers.\n\n" +
		commandHelp();
}
