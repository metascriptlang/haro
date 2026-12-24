import { LazyPath, findProgram, mscExe, path } from "std/build";
import { exists, isDir } from "std/fs";
import { dirname } from "std/fs/path";
import { text } from "./git";
import { hostOs } from "./host";

function above(dir: string): string[] {
	const parent = dirname(dir);
	return parent == dir ? [dir] : [dir, ...above(parent)];
}

const around = above(dirname(mscExe()));
// An installed msc sits in `bin/` with std one level up; a build host's sits beside it.
const home = around.slice(0, 2).find((dir: string): boolean => isDir(`${dir}/std`)) ?? null;
if (home === null) { throw new Error(`no std beside ${mscExe()} or one level above it`); }

export const std = path(`${home}/std`);
export const compilerCHeaders = path(`${home}/src/module/cparse/include`);
export const mscBuild = text(`${home}/BUILD`).split("\n")
	.find((line: string): boolean => line.startsWith("binary ")) ?? "msc";

const ZIG = hostOs == "windows" ? "zig/zig.exe" : "zig/zig";

export function zig(): LazyPath {
	const kept = around.flatMap((dir: string): string[] => [`${dir}/${ZIG}`, `${dir}/.metascript/${ZIG}`]).find(exists) ?? null;
	return path(kept ?? findProgram(["zig"]));
}
