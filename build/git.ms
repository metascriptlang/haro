import { exists, readFile } from "std/fs";

export function text(file: string): string {
	const read = readFile(file);
	return read.ok ? read.value.trim() : "";
}

// The first 12 hex digits of HEAD in the checkout at `root`, read from its .git files, since configure may not
// spawn git; "dev" when the tree is no checkout.
export function headCommit(root: string): string {
	const dotGit = `${root}/.git`;
	const pointer = text(dotGit);
	const gitDir = pointer.startsWith("gitdir: ") ? pointer.slice(8) : dotGit;
	const head = text(`${gitDir}/HEAD`);
	if (head == "") { return "dev"; }
	if (!head.startsWith("ref: ")) { return head.slice(0, 12); }
	const ref = head.slice(5);
	const common = exists(`${gitDir}/commondir`) ? `${gitDir}/${text(`${gitDir}/commondir`)}` : gitDir;
	for (const dir of [gitDir, common]) {
		const loose = text(`${dir}/${ref}`);
		if (loose != "") { return loose.slice(0, 12); }
	}
	for (const line of text(`${common}/packed-refs`).split("\n")) {
		if (line.endsWith(` ${ref}`)) { return line.slice(0, 12); }
	}
	return "dev";
}
