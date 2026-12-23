import {
	BuildNode, LazyPath, Optimize, add, addArgs, addArtifactArg, addCopyFile, addCopyFileToSource, addFileArg, addFileInput, addOutputFileArg, describe,
	executable, fail, getEmittedBin, glob, installDirectory, installFile, mscExe, option, path, runArtifact, setEnvironmentVariable,
	standardOptimizeOption, step, systemCommand, test, updateSourceFiles, writeFiles,
} from "std/build";
import { exists, readDir } from "std/fs";
import { dirname } from "std/fs/path";
import { headCommit, text } from "./tools/build/git";
import { hostOs, hostPlatform } from "./tools/build/host";
import { BundleViews, Bundled, Placed, Written, macBundle } from "./tools/build/macBundle";
import { ran } from "./tools/build/process";
import { SharedBinary, testSuite } from "./tools/build/testSuite";
import { WindowsBundled, deliveredFolder, windowsBundle } from "./tools/build/windowsBundle";
import { zigLibrary } from "./tools/build/zigLibrary";

const optimize = standardOptimizeOption();
const shipped = option("optimize", "Debug, ReleaseSafe or ReleaseFast; the window, the server and the gate's tests default to ReleaseSafe") == null ? Optimize.ReleaseSafe : optimize;
const version = option("version", "the build a window and its server share", headCommit(path(".").resolved()));
const signIdentity = option("signIdentity", "codesign identity for Haro and Haro Server (macOS)", "-");
const objdump = option("objdump", "the llvm-objdump that checks the wasm libghostty-vt", "llvm-objdump");
const chosenTests = option("tests", "only these test files, one -Dtests= each (the gate runs every one by default)", [] as string[]);
const lucideFont = option("lucideFont", "lucide.ttf of lucide-static 1.76.0, for iconFont");
const lobehubIcons = option("lobehubIcons", "the icons directory of @lobehub/icons-static-svg 1.104.0, for iconFont");
const previewDir = option("previewDir", "the folder preview copies Haro-<commit> into (macOS, Windows)");

const macos = hostOs == "macos";
const release = "0.1.4";
const defines = [`haroBuild=${version}`, `haroRelease=${release}`];
// An installed msc sits in `bin/` with std one level up; a build host's sits beside it.
const mscDir = dirname(mscExe());
const mscHome = exists(`${mscDir}/std`) ? mscDir : dirname(mscDir);
const std = path(`${mscHome}/std`);
const compilerCHeaders = path(`${mscHome}/src/module/cparse/include`);
const serverDir = `haro-server/${hostPlatform}`;

export const vt = zigLibrary({
	description: "libghostty-vt",
	source: "vendor/ghostty",
	sources: glob("vendor/ghostty/**"),
	patches: [path("patches/ghostty-win32-input-mode.patch")],
	installSubdir: "ghostty",
	cache: "out/zig-cache",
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
	source: "vendor/ghostty",
	sources: glob("vendor/ghostty/**"),
	patches: [path("patches/ghostty-wasm-embedder.patch"), path("patches/ghostty-win32-input-mode.patch")],
	installSubdir: "wasm",
	cache: "out/zig-cache-wasm",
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
	shared: ["src/app/compilerTests.ms", "src/config/compilerTests.ms"]
		.map((index: string): SharedBinary => ({ entry: path(index), maxRss: 1.4e10 })),
	maxRss: 6e9,
	optimize: shipped,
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

const versionText = writeFiles().add("version", `${version}\n`);
const versionFile = installFile(versionText, `${serverDir}/version`);

const serverResources: Placed[] = [
	{ from: path("assets/shell"), to: "assets/shell" },
	{ from: path("assets/agents"), to: "assets/agents" },
	{ from: path("assets/haro"), to: "assets/haro" },
	{ from: std, to: "metascript/std" },
	{ from: compilerCHeaders, to: "metascript/src/module/cparse/include" },
];

const conpty: Placed[] = ["conpty.dll", "OpenConsole.exe"].map((name: string): Placed =>
	({ from: path(`vendor/conpty/x64/${name}`), to: name }));

// The server's own files on Linux and Windows; on macOS they are its app bundle.
const serverFiles: Placed[] = [
	{ from: getEmittedBin(server), to: hostOs == "windows" ? "haro-server.exe" : "haro-server" },
	...(hostOs == "windows" ? conpty : []),
];

function serverBundle(): Bundled {
	return macBundle({
		name: "Haro Server",
		bundleId: "dev.haro.server",
		version,
		executableName: "haro-server",
		binary: getEmittedBin(server),
		installSubdir: `${serverDir}/Haro Server.app`,
		icon: null,
		resources: serverResources,
		written: [],
		identity: signIdentity,
		views: null,
	});
}

const macServer = macos ? serverBundle() : null;

function serverInstallNode(): BuildNode {
	if (macServer === null) {
		return step({
			description: "haro-server",
			inputs: [
				...serverFiles.map((f: Placed): BuildNode =>
					installFile(writeFiles().addCopyFile(f.from, f.to), `${serverDir}/${f.to}`)),
				...serverResources.map((r: Placed): BuildNode =>
					installDirectory({ source: r.from, installSubdir: `${serverDir}/${r.to}` })),
				versionFile,
			],
		});
	}
	return step({ description: "Haro Server.app", inputs: [macServer.installed, versionFile] });
}

export const serverInstall = serverInstallNode();

// The servers this app carries: the one this graph bundles, and each other platform's server of the same
// version that a build on that platform left in out/haro-server.
function serversOfThisVersion(bundled: LazyPath): Placed[] {
	const found: Placed[] = [
		{ from: bundled, to: `servers/${hostPlatform}/Haro Server.app` },
		{ from: versionText, to: `servers/${hostPlatform}/version` },
	];
	const built = path("out/haro-server").resolved();
	for (const entry of exists(built) ? readDir(built) : []) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		if (name == hostPlatform || name.startsWith("macos-") || text(`${built}/${name}/version`) != version) { continue; }
		found.push({ from: path(`out/haro-server/${name}`), to: `servers/${name}` });
	}
	return found;
}

// What views.ms can reach, as the built window reads it to build a views.ms importing every haro module.
const viewFiles = runArtifact(window, ["--view-files"], { description: "the files views.ms reads" });
const viewRule = viewFiles.addDepFileOutputArg("views.d");
const sibling = (name: string): string => path(`../${name}`).resolved();

const appResources: Placed[] = [
	{ from: path("assets"), to: "assets" },
	{ from: std, to: "metascript/std" },
	{ from: compilerCHeaders, to: "metascript/src/module/cparse/include" },
];
const appWritten: Written[] = [{ to: "assets/haro/build.ms", text: 'const config = { deps: { "neon": "file:../../neon" } };\nexport default config;\n' }];
const appViews: BundleViews = {
	files: viewRule,
	roots: [
		{ dir: path(".").resolved(), to: "haro" },
		...["neon", "void", "yoga", "ion", "pulse"].map((name: string) => ({ dir: sibling(name), to: name })),
	],
};

function appBundle(bundledServer: LazyPath): Bundled {
	return macBundle({
		name: "Haro",
		bundleId: "dev.haro.terminal",
		version,
		executableName: "haro",
		binary: getEmittedBin(window),
		installSubdir: "app/Haro.app",
		icon: path("assets/icon.icns"),
		resources: [...appResources, ...serversOfThisVersion(bundledServer)],
		written: appWritten,
		identity: signIdentity,
		views: appViews,
	});
}

const macApp = macServer !== null ? appBundle(macServer.app) : null;

const carriedServer: Placed[] = [...serverFiles, ...serverResources, { from: versionText, to: "version" }];

const windowsApp: WindowsBundled | null = hostOs != "windows" ? null : windowsBundle({
	name: "Haro",
	binary: getEmittedBin(window),
	beside: conpty.map((f: Placed): LazyPath => f.from),
	resources: [
		...appResources,
		...carriedServer.map((p: Placed): Placed => ({ from: p.from, to: `servers/${hostPlatform}/${p.to}` })),
	],
	written: appWritten,
	views: appViews,
});

export const app = macApp !== null ? macApp.installed : windowsApp !== null ? windowsApp.installed
	: step({ description: "haro (no app bundle on Linux yet)", inputs: [serverInstall] });
export default app;

function previewNode(): BuildNode {
	if (previewDir === null) { return fail("preview needs -DpreviewDir=<folder>, for example -DpreviewDir=$HOME/Desktop"); }
	const name = `${path(previewDir).resolved()}/Haro-${version.slice(0, 7)}`;
	if (windowsApp !== null) { return deliveredFolder(windowsApp.folder, name); }
	if (macApp === null) { return fail("preview builds the app for macOS or Windows, so it runs on one of them"); }
	const dest = `${name}.app`;
	const delivered = systemCommand(["/bin/sh", "-c",
		'if [ -e "$2" ]; then echo "$2 exists; remove it or commit, so each preview names the commit it shows" >&2; exit 1; fi; ' +
		'/usr/bin/ditto "$1" "$2" && /usr/bin/codesign --verify --deep --strict "$2" && echo "preview: $2"', "_"],
		{ description: `preview ${dest}` });
	delivered.addFileArg(macApp.app);
	delivered.addArgs([dest]);
	return delivered;
}

export const preview = previewNode();
