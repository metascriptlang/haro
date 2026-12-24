import { LazyPath, resolved } from "std/build";
import { dirname, resolve } from "std/fs/path";
import { text } from "./git";
import { hostOs } from "./host";

function builtHere(condition: string): boolean {
	return condition.split("&&").every((part: string): boolean => {
		const name = part.trim().replace("!", "");
		return !["macos", "windows", "linux"].includes(name) || (name == hostOs) != part.includes("!");
	});
}

// A test in a top-level `when` of another platform is in no binary of this one.
function holdsTests(file: string): boolean {
	let here = true;
	let taken = false;
	for (const line of text(file).split("\n")) {
		if (line.startsWith("when (") || line.startsWith("} else")) {
			const at = line.indexOf("when (");
			if (at == 0) { taken = false; }
			here = !taken && (at < 0 || builtHere(line.slice(at + 6, line.lastIndexOf(")"))));
			taken = taken || here;
		} else if (line == "}") { here = true; }
		else if (here && line.trimStart().startsWith('test "')) { return true; }
	}
	return false;
}

function importedNames(source: string): string[] {
	const after = (mark: string): string[] => `\n${source}`.split(mark).slice(1)
		.map((rest: string): string => rest.split('"')[0]);
	return [...after(' from "'), ...after('\nimport "')];
}

export function filesEmbeddingMsc(files: LazyPath[]): Set<string> {
	const importers = new Map<string, string[]>();
	const found = new Set<string>();
	const next: string[] = [];
	const add = (file: string): void => {
		if (found.has(file)) { return; }
		found.add(file);
		next.push(file);
	};
	for (const entry of files) {
		const file = entry.resolved();
		for (const name of importedNames(text(file))) {
			if (name.startsWith("msc/")) { add(file); }
			if (!name.startsWith(".")) { continue; }
			const target = resolve(name.endsWith(".ms") ? name : `${name}.ms`, dirname(file));
			const known = importers.get(target) ?? null;
			if (known === null) { importers.set(target, [file]); } else { known.push(file); }
		}
	}
	while (next.length > 0) {
		const file = next.pop()!;
		for (const importer of importers.get(file) ?? []) { add(importer); }
	}
	return found;
}

export function chosenTests(files: LazyPath[], names: string[]): LazyPath[] {
	const tests = files.filter((f: LazyPath): boolean => holdsTests(f.resolved()));
	if (names.length == 0) { return tests; }
	const named = (f: LazyPath, name: string): boolean => f.sub == name || f.sub.endsWith(`/${name}`);
	const unknown = names.filter((name: string): boolean => !tests.some((f: LazyPath): boolean => named(f, name)));
	if (unknown.length > 0) { throw new Error(`-Dtests names no file with a test that runs on this host: ${unknown.join(", ")}`); }
	return tests.filter((f: LazyPath): boolean => names.some((name: string): boolean => named(f, name)));
}
