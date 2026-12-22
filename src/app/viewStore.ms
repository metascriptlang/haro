import { ensureDir, exists, readFile, removeAll, rename, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { JSON, JsonKind } from "std/core/json";
import { ViewStore } from "../surface/surface";
import { stateDir } from "../server/statePaths";

interface Entries {
	keys: string[];
	values: string[];
}

export function viewStorePath(): string {
	return `${stateDir()}/views.json`;
}

function readEntries(path: string): Result<Entries, string> {
	const entries: Entries = { keys: [], values: [] };
	if (path == "" || !exists(path)) { return Result.ok(entries); }
	const text = readFile(path);
	if (!text.ok) { return Result.err(`${path} could not be read: ${text.error.toString()}`); }
	const parsed = JSON.parseValue(text.value);
	if (!parsed.ok) { return Result.err(`${path} is not JSON: ${parsed.error}`); }
	const root = parsed.value;
	if (root.kind != JsonKind.Object) { return Result.err(`${path} must hold an object`); }
	for (let i = 0; i < root.keys.length; i++) {
		const value = root.values[i];
		if (value.kind != JsonKind.String) {
			return Result.err(`${path}: ${root.keys[i]} must be a string`);
		}
		entries.keys.push(root.keys[i]);
		entries.values.push(value.strVal);
	}
	return Result.ok(entries);
}

function entriesText(entries: Entries): string {
	const rows: string[] = [];
	for (let i = 0; i < entries.keys.length; i++) {
		rows.push(`${JSON.stringify(entries.keys[i])}:${JSON.stringify(entries.values[i])}`);
	}
	return `{${rows.join(",")}}\n`;
}

function writeEntries(path: string, entries: Entries): Result<void, string> {
	const made = ensureDir(dirname(path));
	if (!made.ok) { return Result.err(`${dirname(path)} could not be made: ${made.error.toString()}`); }
	const fresh = `${path}.new`;
	const wrote = writeFile(fresh, entriesText(entries));
	if (!wrote.ok) { return Result.err(`${fresh} could not be written: ${wrote.error.toString()}`); }
	const moved = rename(fresh, path);
	if (!moved.ok) { return Result.err(`${path} could not be replaced: ${moved.error.toString()}`); }
	return Result.ok(null);
}

export function openViewStore(path: string, note: (problem: string) => void): ViewStore {
	const read = readEntries(path);
	if (!read.ok) { note(`view store: ${read.error}; kept unchanged`); }
	const writable = read.ok && path != "";
	const entries: Entries = read.ok ? read.value : { keys: [], values: [] };
	return {
		get: (key: string): string | null => {
			const at = entries.keys.indexOf(key);
			return at < 0 ? null : entries.values[at];
		},
		set: (key: string, value: string): void => {
			const at = entries.keys.indexOf(key);
			if (at < 0) {
				entries.keys.push(key);
				entries.values.push(value);
			} else { entries.values[at] = value; }
			if (!writable) { return; }
			const wrote = writeEntries(path, entries);
			if (!wrote.ok) { note(`view store: ${wrote.error}`); }
		},
	};
}

test "a view store reads back what it kept, and an unreadable one is left as it was" {
	const dir = join(tmpDir(), `haro-views-${Date.now()}`);
	const path = join(join(dir, "state"), "views.json");
	const notes: string[] = [];
	const note = (problem: string): void => { notes.push(problem); };
	const first = openViewStore(path, note);
	assert first.get("agents") === null;
	first.set("agents", "a\t1\t\"2\"");
	first.set("other", "x");
	first.set("agents", "b");
	const again = openViewStore(path, note);
	assert again.get("agents") == "b" && again.get("other") == "x";
	assert writeFile(path, "{\"agents\":1}").ok;
	const broken = openViewStore(path, note);
	assert notes.length == 1 && notes[0].includes("agents must be a string"), notes.join(";");
	broken.set("agents", "c");
	assert broken.get("agents") == "c";
	const text = readFile(path);
	assert text.ok && text.value == "{\"agents\":1}";
	assert notes.length == 1;
	const _removed = removeAll(dir);
}
