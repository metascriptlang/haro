import { dirname, isAbsolute, relative } from "std/fs/path";
import {
	Diagnostic,
	callRoutine,
	createInterpreter,
	evalModule,
	selectRoutine,
	unboxBool,
} from "msc/embed/index";
import { Hooks, implementRoutines } from "./hooks";
import { packagesBeside, writeAtomically } from "./packages";

export interface Evaluated {
	json: string;
	hooks: Hooks | null;
}

function runnerOf(importPath: string): string {
	return (
		`import { config as written } from ${JSON.stringify(importPath)};\n` +
		`import { CommandDone, HaroConfig, KeyAnswer, KeyPress, Prompt } from "haro";\n` +
		"const config: HaroConfig = written;\n" +
		"export function configJson(): string {\n" +
		"\tconst { onKey: _onKey, onPrompt: _onPrompt, onCommandDone: _onCommandDone, ...settings } = config;\n" +
		"\treturn JSON.stringify(settings);\n" +
		"}\n" +
		"export function hooked(): boolean {\n" +
		"\treturn config.onKey !== undefined || config.onPrompt !== undefined ||\n" +
		"\t\tconfig.onCommandDone !== undefined;\n" +
		"}\n" +
		"export function onKey(e: KeyPress): KeyAnswer {\n" +
		"\tconst hook = config.onKey;\n" +
		"\treturn hook === undefined ? { handled: false } : hook(e);\n" +
		"}\n" +
		"export function onPrompt(e: Prompt): void {\n" +
		"\tconst hook = config.onPrompt;\n" +
		"\tif (hook !== undefined) { hook(e); }\n" +
		"}\n" +
		"export function onCommandDone(e: CommandDone): void {\n" +
		"\tconst hook = config.onCommandDone;\n" +
		"\tif (hook !== undefined) { hook(e); }\n" +
		"}\n"
	);
}

export function diagnosticText(diagnostics: Diagnostic[]): string {
	return diagnostics
		.map((d: Diagnostic): string => {
			const at = d.line > 0 ? `:${d.line}:${d.column}` : "";
			return `${d.file}${at}: ${d.message}`;
		})
		.join("\n");
}

export function evaluate(
	path: string,
	dir: string,
	api: string,
	metascript: string,
): Result<Evaluated, string> {
	const target = relative(dir, path);
	const importPath =
		target.startsWith(".") || isAbsolute(target) ? target : `./${target}`;
	const runner = runnerOf(importPath);
	try writeAtomically(`${dir}/evaluate.ms`, runner);
	try packagesBeside(path, api);
	const made = createInterpreter(metascript, [dirname(api)]);
	if (!made.ok) {
		return Result.err(
			`running config.ms needs MetaScript's std: ${made.error}`,
		);
	}
	const interp = made.value;
	implementRoutines(interp);
	const ran = evalModule(interp, `${dir}/evaluate.ms`);
	if (!ran.ok) {
		return Result.err(diagnosticText(ran.error));
	}
	const json = try callRoutine(
		interp,
		try selectRoutine(interp, "configJson"),
		[],
	);
	const hooked = try callRoutine(
		interp,
		try selectRoutine(interp, "hooked"),
		[],
	);
	const hooks: Hooks | null = unboxBool(hooked.root)
		? {
				interp: interp,
				onKey: try selectRoutine(interp, "onKey"),
				onPrompt: try selectRoutine(interp, "onPrompt"),
				onCommandDone: try selectRoutine(interp, "onCommandDone"),
			}
		: null;
	return Result.ok({ json: json.text(), hooks: hooks });
}
