import {
	BuildNode, add, addCopyFile, executable, getEmittedBin, installDirectory, installFile, mscExe, option, path,
	standardOptimizeOption, step, writeFiles,
} from "std/build";
import { chmod, copyFile, ensureDir, exists, readDir, readFile, realpath, removeAll, writeFile } from "std/fs";
import { basename, dirname } from "std/fs/path";
import { define } from "std/meta";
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

function ran(program: string, args: string[]): string {
	const started = spawn(program, args, { mergeStderr: true });
	if (!started.ok) { throw new Error(`${program}: ${started.error.message}`); }
	const child = started.value;
	let out = "";
	while (true) {
		const got = child.read(ChildStream.Stdout, 60000);
		if (!got.ok || got.value.ended) { break; }
		out += got.value.data;
	}
	const status = child.wait(60000);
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

export const server = executable({ entry: path("src/server/haroServer.ms"), optimize, defines });
export const window = executable({ entry: path("src/app/haro.ms"), optimize, defines });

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
