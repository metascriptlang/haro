import { ptyEnviron } from "./native";

const REPLACED_NAMES: string[] = [
	"TERM",
	"COLORTERM",
	"TERM_PROGRAM",
	"TERM_PROGRAM_VERSION",
	"TERM_SESSION_ID",
	"VTE_VERSION",
];
const ADDED_ENTRIES: string[] = [
	"TERM=xterm-256color",
	"COLORTERM=truecolor",
	"TERM_PROGRAM=Haro",
];

function nameOf(entry: string, caseless: boolean): string {
	const eq = entry.indexOf("=");
	const name = eq < 0 ? entry : entry.slice(0, eq);
	return caseless ? name.toUpperCase() : name;
}

export function mergedEnv(
	inherited: Vec<string>,
	given: Vec<string>,
	cwd: string,
	caseless: boolean = false,
): Vec<string> {
	const givenNames = given.map((entry: string): string =>
		nameOf(entry, caseless),
	);
	const kept = inherited.filter((entry: string): boolean => {
		const name = nameOf(entry, caseless);
		return !(cwd != "" && name == "PWD") &&
			!REPLACED_NAMES.includes(name) &&
			!givenNames.includes(name);
	});
	let merged: Vec<string> = [...kept, ...ADDED_ENTRIES, ...given];
	if (cwd != "") { merged.push(`PWD=${cwd}`); }
	return merged;
}

function inheritedEnv(): Vec<string> | null {
	const vars = ptyEnviron();
	if (vars == null) { return null; }
	let entries: Vec<string> = [];
	for (let i = 0; vars[i] != null; i++) {
		const entry: cstring = vars[i] as cstring;
		entries.push(entry as string);
	}
	return entries;
}

export function comSpecCommand(inherited: Vec<string>): string {
	const entry = inherited.find(
		(e: string): boolean => nameOf(e, true) == "COMSPEC",
	);
	const value = entry === undefined ? "" : entry.slice(entry.indexOf("=") + 1);
	return value == "" ? "cmd.exe" : value.includes(" ") ? `"${value}"` : value;
}

when (windows) {
	export function defaultCommand(): string {
		return comSpecCommand(inheritedEnv() ?? []);
	}
}

export function sortedByName(entries: Vec<string>): Vec<string> {
	let sorted: Vec<string> = [...entries];
	sorted.sort((a: string, b: string): number => {
		const left = nameOf(a, true);
		const right = nameOf(b, true);
		return left < right ? -1 : left > right ? 1 : 0;
	});
	return sorted;
}

export function childEnv(given: Vec<string>, cwd: string): Vec<string> | null {
	const inherited = inheritedEnv();
	if (inherited === null) { return null; }
	when (windows) {
		return sortedByName(mergedEnv(inherited, given, "", true));
	} else {
		return mergedEnv(inherited, given, cwd);
	}
}

export function envBlock(entries: Vec<string>): Vec<uint8> {
	let block: Vec<uint8> = [];
	for (const entry of entries) {
		block = [...block, ...entry.asBytes(), 0];
	}
	return block;
}
