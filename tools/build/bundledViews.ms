import { exists, readFile, realpath, removeAll } from "std/fs";
import { basename } from "std/fs/path";
import { tmpDir } from "std/os";
import { ran } from "./process";

export interface Placed {
	from: string;
	to: string;
}

// The paths of a make rule's prerequisites, as `haro --view-files` writes them.
function prerequisites(rule: string): string[] {
	const colon = rule.indexOf(": ");
	if (colon < 0) { throw new Error(`a make rule has no ": ": ${rule.slice(0, 80)}`); }
	const found: string[] = [];
	let word = "";
	const body = rule.slice(colon + 2).replaceAll("\\\n", " ");
	for (let i = 0; i < body.length; i++) {
		const c = body[i];
		if (c == "\\" && i + 1 < body.length && body[i + 1] == " ") {
			word += " ";
			i++;
		} else if (c == " " || c == "\n" || c == "\t") {
			if (word != "") { found.push(word); }
			word = "";
		} else {
			word += c;
		}
	}
	if (word != "") { found.push(word); }
	return found;
}

function slashed(path: string): string {
	return path.replaceAll("\\", "/");
}

function under(path: string, root: string): boolean {
	return path == root || path.startsWith(`${root}/`);
}

// Each file views.ms reads, placed under the bundle name of the root it lies in; a file in no named root is
// an error, because the bundle would ship without it.
export function viewResources(rule: string, roots: Placed[]): Placed[] {
	const listed = readFile(rule);
	if (!listed.ok) { throw new Error(`cannot read ${rule}`); }
	const real = roots.filter((r: Placed): boolean => exists(r.from))
		.map((r: Placed): Placed => ({ from: slashed(realpath(r.from)), to: r.to }));
	const placed: Placed[] = [];
	const lost: string[] = [];
	for (const file of prerequisites(listed.value)) {
		const read = slashed(realpath(file));
		const root = real.find((r: Placed): boolean => under(read, r.from)) ?? null;
		if (root === null) {
			lost.push(read);
			continue;
		}
		placed.push({ from: read, to: `${root.to}${read.slice(root.from.length)}` });
	}
	if (lost.length > 0) { throw new Error(`views.ms reads files outside every bundled root: ${lost.slice(0, 5).join(", ")}`); }
	return placed;
}

// The bundled app builds its views from its own Resources only: run it as the build did and refuse a read
// outside the bundle.
export function viewsSelfContained(app: string, main: string, resources: string): void {
	const rule = `${tmpDir()}/haro-bundle-views-${basename(app)}.d`;
	ran(main, ["--view-files", rule], tmpDir());
	const read = readFile(rule);
	const _gone = removeAll(rule);
	if (!read.ok) { throw new Error(`${main} --view-files wrote no ${rule}`); }
	const inside = slashed(realpath(resources));
	const outside = prerequisites(read.value).map((f: string): string => slashed(realpath(f)))
		.filter((f: string): boolean => !under(f, inside));
	if (outside.length > 0) { throw new Error(`the bundled app's views read outside it: ${outside.slice(0, 5).join(", ")}`); }
	console.log(`views read ${prerequisites(read.value).length} files, all inside ${app}`);
}
