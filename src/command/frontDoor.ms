import { commandHelp } from "./cli";

export enum ToolKind {
	Help,
	Commands,
	Check,
}

export struct ToolInvocation = match (kind: ToolKind) {
	ToolKind.Help => {},
	ToolKind.Commands => {},
	ToolKind.Check => { file: string | null },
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
		_ => {
			if (name.startsWith("-")) { return Result.ok(null); }
			return Result.err(`Unknown tool "${name}"; ` +
				"expected help, commands, or check (see haro --help)");
		},
	}
}

export function toolHelp(): string {
	return "Usage: haro [window options]\n" +
		"       haro --help | -h | help\n" +
		"       haro commands\n" +
		"       haro check [--config PATH]\n" +
		"       haro check --help\n\n" +
		"help: Show this help and the window command catalog.\n" +
		"commands: List the window command catalog, without applying it.\n" +
		"check: Type-check and evaluate the current config without opening " +
		"a window or starting a shell.\n" +
		"Config top-level code executes; normal settings are validated.\n" +
		"Uses a fresh load, not cached or last-good config.\n" +
		"--config PATH selects a config file; omission uses the default.\n\n" +
		commandHelp();
}
