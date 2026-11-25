import {
	BuildNode, LazyPath, Optimize, add, addArtifactArg, addCopyFile, addCopyFileToSource, addFileInput, addOutputFileArg, describe, fail, updateSourceFiles, executable, runArtifact, getEmittedBin, glob, installDirectory, installFile,
	mscExe, option, path, standardOptimizeOption, step, test, writeFiles,
} from "std/build";
import { chmod, copyFile, ensureDir, exists, readDir, readFile, realpath, removeAll, writeFile } from "std/fs";
import { basename, dirname } from "std/fs/path";
import { define } from "std/meta";
import { hash } from "std/hash";
import { ChildStream, spawn } from "std/process/child";

function text(file: string): string {
	const read = readFile(file);
	return read.ok ? read.value.trim() : "";
}

function headCommit(): string {
	const dotGit = path(".git").resolved();
	const pointer = text(dotGit);
	const gitDir = pointer.startsWith("gitdir: ") ? pointer.slice(8) : dotGit;
	const head = text(`${gitDir}/HEAD`);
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

function platformOf(os: string, cpu: string): string {
	const arch = cpu == "aarch64" || cpu == "arm64" ? "arm64" : "x64";
	return `${os == "macos" ? "macos" : "linux"}-${arch}`;
}

const LONG_RUN_MS = 3600000;

function ran(program: string, args: string[], cwd: string = ""): string {
	const started = spawn(program, args, { mergeStderr: true, cwd });
	if (!started.ok) { throw new Error(`${program}: ${started.error.message}`); }
	const child = started.value;
	let out = "";
	while (true) {
		const got = child.read(ChildStream.Stdout, LONG_RUN_MS);
		if (!got.ok || got.value.ended) { break; }
		out += got.value.data;
	}
	const status = child.wait(LONG_RUN_MS);
	if (!status.ok || status.value.code != 0) { throw new Error(`${program} ${args.join(" ")} failed: ${out.trim()}`); }
	return out;
}

function lines(out: string): string[] {
	return out.split("\n").map((l: string): string => l.trim()).filter((l: string): boolean => l != "");
}

function imageId(image: string): string {
	const out = lines(ran("/usr/bin/otool", ["-D", image]));
	return out.length > 1 ? out[1] : "";
}

function loadedFromOutsideTheOs(image: string): string[] {
	const id = imageId(image);
	const loaded: string[] = [];
	for (const line of lines(ran("/usr/bin/otool", ["-L", image])).slice(1)) {
		const dep = line.split(" ")[0];
		const system = dep.startsWith("/usr/lib/") || dep.startsWith("/System/") ||
			dep.startsWith("@executable_path/") || dep.startsWith("@loader_path/");
		if (!system && dep != id) { loaded.push(dep); }
	}
	return loaded;
}

function rpathsOf(image: string): string[] {
	const found: string[] = [];
	let inRpath = false;
	for (const line of lines(ran("/usr/bin/otool", ["-l", image]))) {
		if (line.startsWith("cmd ")) { inRpath = line == "cmd LC_RPATH"; }
		if (inRpath && line.startsWith("path ")) { found.push(line.split(" ")[1]); }
	}
	return found;
}

function absoluteRpathsOf(image: string): string[] {
	return rpathsOf(image).filter((r: string): boolean => !r.startsWith("@"));
}

function located(dep: string, images: string[]): string {
	if (!dep.startsWith("@rpath/")) { return exists(dep) ? dep : ""; }
	for (const image of images) {
		for (const rpath of absoluteRpathsOf(image)) {
			const candidate = `${rpath}/${dep.slice(7)}`;
			if (exists(candidate)) { return candidate; }
		}
	}
	return "";
}

function bundleDylibs(image: string, main: string, frameworks: string): void {
	for (const dep of loadedFromOutsideTheOs(image)) {
		const name = basename(dep);
		const bundled = `${frameworks}/${name}`;
		if (!exists(bundled)) {
			const found = located(dep, [image, main]);
			if (found == "") { throw new Error(`${basename(image)} loads ${dep}, which is not on this Mac, so it cannot be bundled`); }
			if (!ensureDir(frameworks).ok || !copyFile(realpath(found), bundled).ok || !chmod(bundled, 0o755).ok) {
				throw new Error(`cannot bundle ${found} at ${bundled}`);
			}
			ran("/usr/bin/install_name_tool", ["-id", `@rpath/${name}`, bundled]);
			bundleDylibs(bundled, main, frameworks);
		}
		if (dep != `@rpath/${name}`) { ran("/usr/bin/install_name_tool", ["-change", dep, `@rpath/${name}`, image]); }
	}
}

function infoPlist(name: string, bundleId: string, executableName: string, icon: boolean): string {
	const entry = (key: string, value: string): string => `\t<key>${key}</key>\n\t<string>${value}</string>\n`;
	return '<?xml version="1.0" encoding="UTF-8"?>\n' +
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n' +
		'<plist version="1.0">\n<dict>\n' +
		entry("CFBundleName", name) + entry("CFBundleDisplayName", name) + entry("CFBundleIdentifier", bundleId) +
		entry("CFBundleExecutable", executableName) + entry("CFBundlePackageType", "APPL") +
		entry("CFBundleVersion", version) + entry("CFBundleShortVersionString", version) +
		entry("LSMinimumSystemVersion", "11.0") +
		entry("NSMicrophoneUsageDescription", `${name} needs the microphone to record audio.`) +
		entry("NSCameraUsageDescription", `${name} needs the camera to show video and take pictures.`) +
		(icon ? entry("CFBundleIconFile", "AppIcon") : "") +
		"\t<key>NSHighResolutionCapable</key>\n\t<true/>\n</dict>\n</plist>\n";
}

interface Placed {
	from: string;
	to: string;
}

interface MacBundle {
	name: string;
	bundleId: string;
	executableName: string;
	binary: string;
	app: string;
	icon: string | null;
	resources: Placed[];
	written: Placed[];
}

function signed(app: string, images: string[]): void {
	for (const image of images) { ran("/usr/bin/codesign", ["--force", "--sign", signIdentity, "--timestamp=none", image]); }
	ran("/usr/bin/codesign", ["--force", "--sign", signIdentity, "--timestamp=none", app]);
	ran("/usr/bin/codesign", ["--verify", "--deep", "--strict", app]);
}

function madeBundle(b: MacBundle): void {
	const contents = `${b.app}/Contents`;
	const main = `${contents}/MacOS/${b.executableName}`;
	const frameworks = `${contents}/Frameworks`;
	const resources = `${contents}/Resources`;
	const _old = removeAll(b.app);
	if (!ensureDir(`${contents}/MacOS`).ok || !copyFile(b.binary, main).ok || !chmod(main, 0o755).ok) {
		throw new Error(`cannot place ${b.binary} at ${main}`);
	}
	bundleDylibs(main, main, frameworks);
	const dylibs = exists(frameworks) ? lines(ran("/bin/ls", [frameworks])).map((n: string): string => `${frameworks}/${n}`) : [];
	for (const image of [main, ...dylibs]) {
		for (const rpath of absoluteRpathsOf(image)) { ran("/usr/bin/install_name_tool", ["-delete_rpath", rpath, image]); }
	}
	if (!ensureDir(resources).ok) { throw new Error(`cannot create ${resources}`); }
	const icon = b.icon;
	if (icon !== null && !copyFile(icon, `${resources}/AppIcon.icns`).ok) { throw new Error(`cannot copy ${icon}`); }
	for (const placed of b.resources) { ran("/usr/bin/ditto", [placed.from, `${resources}/${placed.to}`]); }
	for (const file of b.written) {
		if (!writeFile(`${resources}/${file.to}`, file.from).ok) { throw new Error(`cannot write ${resources}/${file.to}`); }
	}
	if (!writeFile(`${contents}/Info.plist`, infoPlist(b.name, b.bundleId, b.executableName, icon !== null)).ok) {
		throw new Error(`cannot write ${contents}/Info.plist`);
	}
	signed(b.app, dylibs);
}

const optimize = standardOptimizeOption();
const version = option("version", "the build a window and its server share", headCommit());
const signIdentity = option("signIdentity", "codesign identity for Haro and Haro Server (macOS)", "-");
const hostOs: string = @comptime { return define("os"); };
const hostCpu: string = @comptime { return define("cpu"); };
const platform = platformOf(hostOs, hostCpu);
const macos = hostOs == "macos";
const defines = [`haroBuild=${version}`];
const std = `${dirname(dirname(mscExe()))}/std`;
const serverDir = `haro-server/${platform}`;
const versionFile = writeFiles().add("version", `${version}\n`);

function zigProgram(): string {
	const bundled = `${dirname(dirname(mscExe()))}/zig/zig`;
	const onPath = spawn("zig", ["version"]);
	if (onPath.ok) {
		const _done = onPath.value.wait(LONG_RUN_MS);
		return "zig";
	}
	if (exists(bundled)) { return bundled; }
	throw new Error(`no zig on PATH or at ${bundled}; libghostty-vt is built with zig`);
}

interface VtBuild {
	src: string;
	out: string;
	library: string;
	patches: string[];
	zigArgs: string[];
	cache: string;
}

function builtLibghostty(b: VtBuild): void {
	const vendor = path("vendor/ghostty").resolved();
	const src = path(b.src).resolved();
	const out = path(b.out).resolved();
	const checkout = exists(`${vendor}/.git`);
	const rev = checkout ? ran("git", ["-C", vendor, "rev-parse", "HEAD"]).trim() : "dev";
	const zig = zigProgram();
	const patched = b.patches.map((p: string): string => `${hash(text(path(p).resolved()))}`).join(",");
	const stamp = `${rev}\n${patched}\n${ran(zig, ["version"]).trim()}\n${b.zigArgs.join(" ")}`.trim();
	if (exists(`${out}/${b.library}`) && text(`${out}/.built`) == stamp) { return; }
	const _src = removeAll(src);
	const _out = removeAll(out);
	if (!ensureDir(src).ok || !ensureDir(out).ok) { throw new Error(`cannot create ${src} and ${out}`); }
	if (checkout) {
		const archive = `${src}.tar`;
		ran("git", ["-C", vendor, "archive", "-o", archive, "HEAD"]);
		ran("tar", ["-x", "-f", archive, "-C", src]);
		const _archive = removeAll(archive);
		for (const patch of b.patches) { ran("git", ["apply", `--directory=${b.src}`, path(patch).resolved()], path(".").resolved()); }
	} else {
		ran("cp", ["-R", `${vendor}/.`, `${src}/`]);
		for (const patch of b.patches) { ran("patch", ["-p1", "-i", path(patch).resolved()], src); }
	}
	ran(zig, ["build", ...b.zigArgs, "-Demit-lib-vt", "-Doptimize=ReleaseFast", `-Dversion-string=0.0.0-dev+${rev.slice(0, 7)}`,
		"--cache-dir", path(b.cache).resolved()], src);
	for (const entry of readDir(`${src}/zig-out/lib`)) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		if (name.includes("ghostty-vt")) { ran("cp", ["-R", `${src}/zig-out/lib/${name}`, `${out}/${name}`]); }
	}
	if (!writeFile(`${out}/.built`, stamp).ok) { throw new Error(`cannot write ${out}/.built`); }
}

function builtVt(): void {
	builtLibghostty({
		src: "out/ghostty-src",
		out: "out/ghostty",
		library: hostOs == "windows" ? "ghostty-vt-static.lib" : "libghostty-vt.a",
		patches: ["patches/ghostty-win32-input-mode.patch"],
		zigArgs: hostOs == "windows" ? ["-Dtarget=native-windows-gnu"] : [],
		cache: "out/zig-cache",
	});
}

const objdump = option("objdump", "the llvm-objdump that checks the wasm libghostty-vt", "llvm-objdump");

function builtVtWasm(): void {
	builtLibghostty({
		src: "out/ghostty-wasm-src",
		out: "out/wasm",
		library: "libghostty-vt.a",
		patches: ["patches/ghostty-wasm-embedder.patch", "patches/ghostty-win32-input-mode.patch"],
		zigArgs: ["-Dtarget=wasm32-freestanding"],
		cache: "out/zig-cache-wasm",
	});
	const disassembly = ran(objdump, ["-d", path("out/wasm/libghostty-vt.a").resolved()]);
	if (!disassembly.includes("file format wasm")) { throw new Error(`${objdump} did not read libghostty-vt.a as wasm`); }
	const grows = disassembly.split("\n").filter((line: string): boolean => line.includes("memory.grow")).length;
	console.log(`memory.grow instructions in libghostty-vt.a: ${grows}`);
	if (grows != 0) { throw new Error("libghostty-vt.a still grows linear memory itself"); }
}

export const vt = step({ description: "libghostty-vt", inputs: [], make: builtVt });
export const vtWasm = step({ description: "libghostty-vt for the web build", inputs: [], make: builtVtWasm });

export const server = executable({ entry: path("src/server/haroServer.ms"), optimize, defines });
export const window = executable({ entry: path("src/app/haro.ms"), optimize, defines });
server.deps.push(vt);
window.deps.push(vt);

function holdsTests(file: string): boolean {
	return text(file).split("\n").some((line: string): boolean => line.trimStart().startsWith('test "'));
}

const chosenTests = option("tests", "only these test files, one -Dtests= each (the gate runs every one by default)", [] as string[]);

function suite(): BuildNode[] {
	const files = [...glob("src/**/*.ms"), ...glob("bench/**/*.ms")]
		.filter((p: LazyPath): boolean => !p.sub.includes("/out/") && holdsTests(p.resolved()))
		.filter((p: LazyPath): boolean => chosenTests.length == 0 || chosenTests.some((t: string): boolean => p.sub.endsWith(t)));
	return files.map((entry: LazyPath): BuildNode => {
		const t = test({ entry, testsInDir: true, maxRss: 4e9 });
		t.describe(`test ${entry.sub}`);
		t.addFileInput(path("assets"));
		t.addFileInput(path("fixtures"));
		t.deps.push(vt);
		return t;
	});
}

const serverCheckExe = executable({ entry: path("src/server/serverCheck.ms"), optimize, defines });
export const serverCheck = runArtifact(serverCheckExe, [], { description: "drive the built haro-server end to end", expectExitCode: 0 });
serverCheck.addArtifactArg(server);

const benchExe = executable({ entry: path("bench/serverPath.ms"), optimize: Optimize.ReleaseSafe, defines });
benchExe.deps.push(vt);
const mscBuild = text(`${dirname(dirname(mscExe()))}/BUILD`).split("\n").find((l: string): boolean => l.startsWith("binary ")) ?? "msc";

export const bench = runArtifact(benchExe, [], { env: { BENCH_COMMIT: version, BENCH_MSC: mscBuild }, description: "bench/serverPath.ms" });

const lucideFont = option("lucideFont", "lucide.ttf of lucide-static 1.76.0, for iconFont");
const lobehubIcons = option("lobehubIcons", "the icons directory of @lobehub/icons-static-svg 1.104.0, for iconFont");
const iconFontExe = executable({ entry: path("tools/iconFont.ms"), optimize });

function iconFontNode(): BuildNode {
	if (lucideFont === null || lobehubIcons === null) {
		return fail("iconFont needs -DlucideFont=<lucide-static 1.76.0>/font/lucide.ttf and -DlobehubIcons=<@lobehub/icons-static-svg 1.104.0>/icons");
	}
	const made = runArtifact(iconFontExe, [path(lucideFont).resolved(), path(lobehubIcons).resolved()], { description: "assets/LucideIcons.ttf" });
	made.addFileInput(path(lucideFont));
	made.addFileInput(path(lobehubIcons));
	const font = made.addOutputFileArg("LucideIcons.ttf");
	const written = updateSourceFiles();
	written.addCopyFileToSource(font, path("assets/LucideIcons.ttf"));
	return written;
}

export const iconFont = iconFontNode();

export const gate = step({ description: "every test of Haro", inputs: suite() });

function plainServer(): BuildNode {
	return step({
		description: "haro-server",
		inputs: [
			installFile(writeFiles().addCopyFile(getEmittedBin(server), "haro-server"), `${serverDir}/haro-server`),
			installDirectory({ source: path("assets/shell"), installSubdir: `${serverDir}/assets/shell` }),
			installDirectory({ source: path("assets/haro"), installSubdir: `${serverDir}/assets/haro` }),
			installDirectory({ source: path(std), installSubdir: `${serverDir}/metascript/std` }),
			installFile(versionFile, `${serverDir}/version`),
		],
	});
}

function serverApp(): BuildNode {
	return step({
		description: "Haro Server.app",
		inputs: [server, installFile(versionFile, `${serverDir}/version`)],
		make: (): void => {
			madeBundle({
				name: "Haro Server",
				bundleId: "dev.haro.server",
				executableName: "haro-server",
				binary: path("out/server").resolved(),
				app: path(`out/${serverDir}/Haro Server.app`).resolved(),
				icon: null,
				resources: [
					{ from: path("assets/shell").resolved(), to: "assets/shell" },
					{ from: path("assets/haro").resolved(), to: "assets/haro" },
					{ from: std, to: "metascript/std" },
				],
				written: [],
			});
		},
	});
}

export const serverInstall = macos ? serverApp() : plainServer();

function serversOfThisVersion(): Placed[] {
	const built = path("out/haro-server").resolved();
	const found: Placed[] = [];
	for (const entry of readDir(built)) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		if (text(`${built}/${name}/version`) == version) { found.push({ from: `${built}/${name}`, to: `servers/${name}` }); }
	}
	return found;
}

function haroApp(): BuildNode {
	return step({
		description: "Haro.app",
		inputs: [window, serverInstall],
		make: (): void => {
			madeBundle({
				name: "Haro",
				bundleId: "dev.haro.terminal",
				executableName: "haro",
				binary: path("out/window").resolved(),
				app: path("out/app/Haro.app").resolved(),
				icon: path("assets/icon.icns").resolved(),
				resources: [
					{ from: path("assets").resolved(), to: "assets" },
					{ from: path("../neon/src").resolved(), to: "neon/src" },
					{ from: std, to: "metascript/std" },
					...serversOfThisVersion(),
				],
				written: [{ from: 'const config = { deps: { "neon": "file:../../neon" } };\nexport default config;\n', to: "assets/haro/build.ms" }],
			});
		},
	});
}

export const app = macos ? haroApp() : step({ description: "haro (no app bundle outside macOS yet)", inputs: [serverInstall] });
export default app;
