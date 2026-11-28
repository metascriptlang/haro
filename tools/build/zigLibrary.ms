import { BuildNode, LazyPath, mscExe, step } from "std/build";
import { ensureDir, exists, readDir, removeAll, writeFile } from "std/fs";
import { dirname } from "std/fs/path";
import { hash } from "std/hash";
import { text } from "./git";
import { ran, runs } from "./process";

export interface ZigLibrary {
	description: string;
	source: LazyPath;
	patches: LazyPath[];
	work: LazyPath;
	out: LazyPath;
	cache: LazyPath;
	library: string;
	copied: string;
	zigArgs: string[];
	checked?: ((library: string) => void) | null;
}

function zigProgram(): string {
	if (runs("zig")) { return "zig"; }
	const bundled = `${dirname(dirname(mscExe()))}/zig/zig`;
	if (exists(bundled)) { return bundled; }
	throw new Error(`no zig on PATH or at ${bundled}`);
}

function built(z: ZigLibrary): void {
	const source = z.source.resolved();
	const work = z.work.resolved();
	const out = z.out.resolved();
	if (!exists(`${source}/.git`)) { throw new Error(`${source} is not a git checkout (an uninitialised submodule is an empty directory): run git submodule update --init vendor/ghostty`); }
	const rev = ran("git", ["-C", source, "rev-parse", "HEAD"]).trim();
	const zig = zigProgram();
	const patched = z.patches.map((p: LazyPath): string => `${hash(text(p.resolved()))}`).join(",");
	const stamp = `${rev}\n${patched}\n${ran(zig, ["version"]).trim()}\n${z.zigArgs.join(" ")}`.trim();
	if (exists(`${out}/${z.library}`) && text(`${out}/.built`) == stamp) { return; }
	const _work = removeAll(work);
	const _out = removeAll(out);
	if (!ensureDir(work).ok || !ensureDir(out).ok) { throw new Error(`cannot create ${work} and ${out}`); }
	const archive = `${work}.tar`;
	ran("git", ["-C", source, "archive", "-o", archive, "HEAD"]);
	ran("tar", ["-x", "-f", archive, "-C", work]);
	const _archive = removeAll(archive);
	for (const patch of z.patches) { ran("patch", ["-p1", "-i", patch.resolved()], work); }
	ran(zig, ["build", ...z.zigArgs, `-Dversion-string=0.0.0-dev+${rev.slice(0, 7)}`, "--cache-dir", z.cache.resolved()], work);
	for (const entry of readDir(`${work}/zig-out/lib`)) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		if (name.includes(z.copied)) { ran("cp", ["-R", `${work}/zig-out/lib/${name}`, `${out}/${name}`]); }
	}
	const checked = z.checked ?? null;
	if (checked !== null) { checked(`${out}/${z.library}`); }
	if (!writeFile(`${out}/.built`, stamp).ok) { throw new Error(`cannot write ${out}/.built`); }
}

export function zigLibrary(z: ZigLibrary): BuildNode {
	return step({ description: z.description, inputs: [], make: (): void => { built(z); } });
}
