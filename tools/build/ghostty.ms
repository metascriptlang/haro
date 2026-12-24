import { BuildNode, option } from "std/build";
import { hostOs } from "./host";
import { ran } from "./process";
import { repoGlob, repoPath } from "./repo";
import { zigLibrary } from "./zigLibrary";

const objdump = option("objdump", "the llvm-objdump that checks the wasm libghostty-vt", "llvm-objdump");
const SOURCE = "vendor/ghostty";
const sources = repoGlob(`${SOURCE}/**`);
const win32InputMode = repoPath("patches/ghostty-win32-input-mode.patch");

const hostArgs: string[] = match (hostOs) {
	"windows" => ["-Dtarget=native-windows-gnu"],
	"linux" => ["-Dtarget=native-linux-gnu.2.31"],
	_ => ["-Demit-xcframework=false"],
};

export const vt: BuildNode = zigLibrary({
	description: "libghostty-vt",
	source: SOURCE,
	sources,
	patches: [win32InputMode],
	installSubdir: "ghostty",
	cache: "out/zig-cache",
	library: hostOs == "windows" ? "ghostty-vt-static.lib" : "libghostty-vt.a",
	copied: "ghostty-vt",
	zigArgs: [...hostArgs, "-Demit-lib-vt", "-Doptimize=ReleaseFast"],
});

function neverGrowsMemory(library: string): void {
	const disassembly = ran(objdump, ["-d", library]);
	if (!disassembly.includes("file format wasm")) { throw new Error(`${objdump} did not read ${library} as wasm`); }
	const grows = disassembly.split("\n").filter((line: string): boolean => line.includes("memory.grow")).length;
	console.log(`memory.grow instructions in libghostty-vt.a: ${grows}`);
	if (grows != 0) { throw new Error("libghostty-vt.a still grows linear memory itself"); }
}

export const vtWasm: BuildNode = zigLibrary({
	description: "libghostty-vt for the web build",
	source: SOURCE,
	sources,
	patches: [repoPath("patches/ghostty-wasm-embedder.patch"), win32InputMode],
	installSubdir: "wasm",
	cache: "out/zig-cache-wasm",
	library: "libghostty-vt.a",
	copied: "libghostty-vt.a",
	zigArgs: ["-Dtarget=wasm32-freestanding", "-Demit-lib-vt", "-Doptimize=ReleaseFast"],
	checked: neverGrowsMemory,
});
