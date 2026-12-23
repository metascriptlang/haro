import { copyFile, ensureDir, isDir, readDir, removeAll, writeFile } from "std/fs";
import { basename, dirname } from "std/fs/path";
import { argv, exit } from "std/process";
import { Placed, viewResources, viewsSelfContained } from "./build/bundledViews";

function placed(from: string, to: string): void {
	if (!isDir(from)) {
		if (!ensureDir(dirname(to)).ok || !copyFile(from, to).ok) { throw new Error(`cannot copy ${from} to ${to}`); }
		return;
	}
	if (!ensureDir(to).ok) { throw new Error(`cannot create ${to}`); }
	for (const entry of readDir(from)) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		placed(`${from}/${name}`, `${to}/${name}`);
	}
}

const USAGE = "windowsBundle <folder> --exe NAME --binary F [--beside F]... [--resource FROM TO]... [--written TO TEXT]... " +
	"--view-files RULE (--root DIR TO)... --depfile RULE";

function made(args: string[]): void {
	const folder = args[0];
	const resources = `${folder}/resources`;
	let exe = "";
	let binary = "";
	let rule = "";
	let depfile = "";
	const beside: string[] = [];
	const copies: Placed[] = [];
	const written: Placed[] = [];
	const roots: Placed[] = [];
	let i = 1;
	const next = (flag: string): string => {
		if (i >= args.length) { throw new Error(`${flag} needs a value: ${USAGE}`); }
		i += 1;
		return args[i - 1];
	};
	while (i < args.length) {
		const flag = next("");
		if (flag == "--exe") { exe = next(flag); }
		else if (flag == "--binary") { binary = next(flag); }
		else if (flag == "--beside") { beside.push(next(flag)); }
		else if (flag == "--resource") { copies.push({ from: next(flag), to: next(flag) }); }
		else if (flag == "--written") { written.push({ to: next(flag), from: next(flag) }); }
		else if (flag == "--view-files") { rule = next(flag); }
		else if (flag == "--root") { roots.push({ from: next(flag), to: next(flag) }); }
		else if (flag == "--depfile") { depfile = next(flag); }
		else { throw new Error(`unknown argument ${flag}: ${USAGE}`); }
	}
	if (exe == "" || binary == "" || rule == "" || depfile == "") { throw new Error(`a required argument is missing: ${USAGE}`); }
	const _old = removeAll(folder);
	const main = `${folder}/${exe}`;
	placed(binary, main);
	for (const file of beside) { placed(file, `${folder}/${basename(file)}`); }
	const views = viewResources(rule, roots);
	const copied = views.map((p: Placed): string => p.from.replaceAll(" ", "\\ ")).join(" \\\n  ");
	if (!writeFile(depfile, `bundle: ${copied}\n`).ok) { throw new Error(`cannot write ${depfile}`); }
	for (const p of [...copies, ...views]) { placed(p.from, `${resources}/${p.to}`); }
	for (const file of written) {
		if (!writeFile(`${resources}/${file.to}`, file.from).ok) { throw new Error(`cannot write ${resources}/${file.to}`); }
	}
	viewsSelfContained(folder, main, resources);
}

function main(): int32 {
	if (argv.length < 2) { console.error(USAGE); return 2; }
	try {
		made(argv.slice(1));
	} catch (e) {
		console.error(`windowsBundle: ${(e as Error).message}`);
		return 1;
	}
	return 0;
}

exit(main());
