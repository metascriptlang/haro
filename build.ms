import {
	BuildNode, LazyPath, Optimize, add, addArtifactArg, addCopyFile, addCopyFileToSource, addFileInput, addOutputFileArg, describe,
	executable, fail, getEmittedBin, glob, installDirectory, installFile, mscExe, option, path, runArtifact, setEnvironmentVariable,
	standardOptimizeOption, step, test, updateSourceFiles, writeFiles,
} from "std/build";
import { readDir } from "std/fs";
import { dirname } from "std/fs/path";
import { headCommit, text } from "./tools/build/git";
import { hostOs, hostPlatform } from "./tools/build/host";
import { Placed, macBundle } from "./tools/build/macBundle";
import { ran } from "./tools/build/process";
import { testSuite } from "./tools/build/testSuite";
import { zigLibrary } from "./tools/build/zigLibrary";

const optimize = standardOptimizeOption();
const shipped = option("optimize", "Debug, ReleaseSafe or ReleaseFast; the window and server default to ReleaseSafe") == null ? Optimize.ReleaseSafe : optimize;
const version = option("version", "the build a window and its server share", headCommit(path(".").resolved()));
const signIdentity = option("signIdentity", "codesign identity for Haro and Haro Server (macOS)", "-");
const objdump = option("objdump", "the llvm-objdump that checks the wasm libghostty-vt", "llvm-objdump");
const chosenTests = option("tests", "only these test files, one -Dtests= each (the gate runs every one by default)", [] as string[]);
const lucideFont = option("lucideFont", "lucide.ttf of lucide-static 1.76.0, for iconFont");
const lobehubIcons = option("lobehubIcons", "the icons directory of @lobehub/icons-static-svg 1.104.0, for iconFont");

const macos = hostOs == "macos";
const defines = [`haroBuild=${version}`];
const std = path(`${dirname(dirname(mscExe()))}/std`);
const serverDir = `haro-server/${hostPlatform}`;

export const vt = zigLibrary({
	description: "libghostty-vt",
	source: path("vendor/ghostty"),
	patches: [path("patches/ghostty-win32-input-mode.patch")],
	work: path("out/ghostty-src"),
	out: path("out/ghostty"),
	cache: path("out/zig-cache"),
	library: hostOs == "windows" ? "ghostty-vt-static.lib" : "libghostty-vt.a",
	copied: "ghostty-vt",
	zigArgs: [
		...(hostOs == "windows" ? ["-Dtarget=native-windows-gnu"] : []),
		...(hostOs == "linux" ? ["-Dtarget=native-linux-gnu.2.31"] : []),
		"-Demit-lib-vt", "-Doptimize=ReleaseFast",
	],
});

export const vtWasm = zigLibrary({
	description: "libghostty-vt for the web build",
	source: path("vendor/ghostty"),
	patches: [path("patches/ghostty-wasm-embedder.patch"), path("patches/ghostty-win32-input-mode.patch")],
	work: path("out/ghostty-wasm-src"),
	out: path("out/wasm"),
	cache: path("out/zig-cache-wasm"),
	library: "libghostty-vt.a",
	copied: "libghostty-vt.a",
	zigArgs: ["-Dtarget=wasm32-freestanding", "-Demit-lib-vt", "-Doptimize=ReleaseFast"],
	checked: (library: string): void => {
		const disassembly = ran(objdump, ["-d", library]);
		if (!disassembly.includes("file format wasm")) { throw new Error(`${objdump} did not read ${library} as wasm`); }
		const grows = disassembly.split("\n").filter((line: string): boolean => line.includes("memory.grow")).length;
		console.log(`memory.grow instructions in libghostty-vt.a: ${grows}`);
		if (grows != 0) { throw new Error("libghostty-vt.a still grows linear memory itself"); }
	},
});

export const server = executable({ entry: path("src/server/haroServer.ms"), optimize: shipped, defines });
export const window = executable({ entry: path("src/app/haro.ms"), optimize: shipped, defines });
server.deps.push(vt);
window.deps.push(vt);

const installProcessTest = path("fixtures/serverInstall/processTest.ms");

function serverInstallCheckNode(): BuildNode {
	const entry = path("fixtures/serverInstall/candidate.ms");
	const a = executable({ entry, optimize, defines: [...defines, "installVariant=A"] });
	const b = executable({ entry, optimize, defines: [...defines, "installVariant=B"] });
	const local = executable({ entry: path("fixtures/serverInstall/local.ms"), optimize, defines });
	local.deps.push(vt);
	const proof = test({ entry: installProcessTest, testsInDir: true, maxRss: 8e9 });
	proof.describe("install the server through the CLI and local caller");
	proof.setEnvironmentVariable("HARO_INSTALL_CLI", server);
	proof.setEnvironmentVariable("HARO_INSTALL_CANDIDATE_A", a);
	proof.setEnvironmentVariable("HARO_INSTALL_CANDIDATE_B", b);
	proof.setEnvironmentVariable("HARO_INSTALL_LOCAL", local);
	return proof;
}

export const serverInstallCheck = hostOs == "windows"
	? fail("serverInstallCheck requires a Unix server")
	: serverInstallCheckNode();

export const gate = testSuite({
	description: "every test of Haro",
	files: [...glob("src/**/*.ms"), ...glob("bench/**/*.ms")],
	only: chosenTests,
	inputs: [path("assets"), path("fixtures")],
	after: [vt],
	maxRss: 8e9,
});
if (hostOs != "windows" && (chosenTests.length == 0 ||
	chosenTests.some((file: string): boolean => installProcessTest.sub.endsWith(file)))) {
	gate.deps.push(serverInstallCheck);
}

const serverCheckExe = executable({ entry: path("src/server/serverCheck.ms"), optimize, defines });
export const serverCheck = runArtifact(serverCheckExe, [], { description: "drive the built haro-server end to end", expectExitCode: 0 });
serverCheck.addArtifactArg(server);

const benchExe = executable({ entry: path("bench/serverPath.ms"), optimize: Optimize.ReleaseSafe, defines });
benchExe.deps.push(vt);
const mscBuild = text(`${dirname(dirname(mscExe()))}/BUILD`).split("\n").find((l: string): boolean => l.startsWith("binary ")) ?? "msc";
export const bench = runArtifact(benchExe, [], { env: { BENCH_COMMIT: version, BENCH_MSC: mscBuild }, description: "bench/serverPath.ms" });

function iconFontNode(): BuildNode {
	if (lucideFont === null || lobehubIcons === null) {
		return fail("iconFont needs -DlucideFont=<lucide-static 1.76.0>/font/lucide.ttf and -DlobehubIcons=<@lobehub/icons-static-svg 1.104.0>/icons");
	}
	const iconFontExe = executable({ entry: path("tools/iconFont.ms"), optimize });
	const made = runArtifact(iconFontExe, [path(lucideFont).resolved(), path(lobehubIcons).resolved()], { description: "assets/LucideIcons.ttf" });
	made.addFileInput(path(lucideFont));
	made.addFileInput(path(lobehubIcons));
	const written = updateSourceFiles();
	written.addCopyFileToSource(made.addOutputFileArg("LucideIcons.ttf"), path("assets/LucideIcons.ttf"));
	return written;
}

export const iconFont = iconFontNode();

const versionFile = installFile(writeFiles().add("version", `${version}\n`), `${serverDir}/version`);

function serverInstallNode(): BuildNode {
	if (!macos) {
		return step({
			description: "haro-server",
			inputs: [
				installFile(writeFiles().addCopyFile(getEmittedBin(server), "haro-server"), `${serverDir}/haro-server`),
				installDirectory({ source: path("assets/shell"), installSubdir: `${serverDir}/assets/shell` }),
				installDirectory({ source: path("assets/haro"), installSubdir: `${serverDir}/assets/haro` }),
				installDirectory({ source: std, installSubdir: `${serverDir}/metascript/std` }),
				versionFile,
			],
		});
	}
	return macBundle({
		name: "Haro Server",
		bundleId: "dev.haro.server",
		version,
		executableName: "haro-server",
		binary: path("out/server"),
		app: path(`out/${serverDir}/Haro Server.app`),
		icon: null,
		resources: (): Placed[] => [
			{ from: path("assets/shell").resolved(), to: "assets/shell" },
			{ from: path("assets/haro").resolved(), to: "assets/haro" },
			{ from: std.resolved(), to: "metascript/std" },
		],
		written: [],
		identity: signIdentity,
		after: [server, versionFile],
	});
}

export const serverInstall = serverInstallNode();

const MAC_SERVER_ENTRIES = ["Haro Server.app", "version"];

function serversOfThisVersion(): Placed[] {
	const built = path("out/haro-server").resolved();
	const found: Placed[] = [];
	for (const entry of readDir(built)) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		if (text(`${built}/${name}/version`) != version) { continue; }
		if (!name.startsWith("macos-")) {
			found.push({ from: `${built}/${name}`, to: `servers/${name}` });
			continue;
		}
		for (const made of MAC_SERVER_ENTRIES) {
			found.push({ from: `${built}/${name}/${made}`, to: `servers/${name}/${made}` });
		}
	}
	return found;
}

function viewSources(): Placed[] {
	return [...glob("src/**/*.ms"), ...glob("src/**/*.h")]
		.filter((f: LazyPath): boolean => !f.sub.includes("/out/") && !f.sub.endsWith("Test.ms"))
		.map((f: LazyPath): Placed => ({ from: f.resolved(), to: `haro/${f.sub}` }));
}

function appNode(): BuildNode {
	if (!macos) { return step({ description: "haro (no app bundle outside macOS yet)", inputs: [serverInstall] }); }
	return macBundle({
		name: "Haro",
		bundleId: "dev.haro.terminal",
		version,
		executableName: "haro",
		binary: path("out/window"),
		app: path("out/app/Haro.app"),
		icon: path("assets/icon.icns"),
		resources: (): Placed[] => [
			{ from: path("assets").resolved(), to: "assets" },
			{ from: path("assets/haro").resolved(), to: "haro/assets/haro" },
			...viewSources(),
			{ from: path("../neon/src").resolved(), to: "neon/src" },
			{ from: path("../void/src").resolved(), to: "void/src" },
			{ from: path("../yoga/src").resolved(), to: "yoga/src" },
			{ from: path("../ion/src").resolved(), to: "ion/src" },
			{ from: std.resolved(), to: "metascript/std" },
			...serversOfThisVersion(),
		],
		written: [{ from: 'const config = { deps: { "neon": "file:../../neon" } };\nexport default config;\n', to: "assets/haro/build.ms" }],
		identity: signIdentity,
		after: [window, serverInstall],
	});
}

export const app = appNode();
export default app;
