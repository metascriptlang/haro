import { chmod, copyFile, ensureDir, exists, realpath, removeAll, writeFile } from "std/fs";
import { basename, dirname } from "std/fs/path";
import { argv, exit } from "std/process";
import { Placed, viewResources, viewsSelfContained } from "./build/bundledViews";
import { lines, ran } from "./build/process";

interface Bundle {
	app: string;
	name: string;
	bundleId: string;
	version: string;
	executableName: string;
	identity: string;
	sdl3Prefix: string;
	binary: string;
	icon: string;
	resources: Placed[];
	written: Placed[];
	viewFiles: string;
	roots: Placed[];
	checkViews: boolean;
	depfile: string;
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

function absoluteRpathsOf(image: string): string[] {
	const found: string[] = [];
	let inRpath = false;
	for (const line of lines(ran("/usr/bin/otool", ["-l", image]))) {
		if (line.startsWith("cmd ")) { inRpath = line == "cmd LC_RPATH"; }
		if (inRpath && line.startsWith("path ")) { found.push(line.split(" ")[1]); }
	}
	return found.filter((r: string): boolean => !r.startsWith("@"));
}

function located(b: Bundle, dep: string, images: string[]): string {
	if (b.sdl3Prefix != "" && basename(dep) == "libSDL3.0.dylib") {
		// -lSDL3 opens the unversioned linker name, not the install name it records.
		const linked = `${b.sdl3Prefix}/lib/libSDL3.dylib`;
		if (!exists(linked) || imageId(linked) != dep) {
			throw new Error(`${linked} does not provide the linked install name ${dep}`);
		}
		return linked;
	}
	if (!dep.startsWith("@rpath/")) { return exists(dep) ? dep : ""; }
	for (const image of images) {
		for (const rpath of absoluteRpathsOf(image)) {
			const candidate = `${rpath}/${dep.slice(7)}`;
			if (exists(candidate)) { return candidate; }
		}
	}
	return "";
}

function bundleDylibs(b: Bundle, image: string, main: string, frameworks: string): void {
	for (const dep of loadedFromOutsideTheOs(image)) {
		const name = basename(dep);
		const bundled = `${frameworks}/${name}`;
		if (!exists(bundled)) {
			const found = located(b, dep, [image, main]);
			if (found == "") { throw new Error(`${basename(image)} loads ${dep}, which is not on this Mac, so it cannot be bundled`); }
			if (!ensureDir(frameworks).ok || !copyFile(realpath(found), bundled).ok || !chmod(bundled, 0o755).ok) {
				throw new Error(`cannot bundle ${found} at ${bundled}`);
			}
			ran("/usr/bin/install_name_tool", ["-id", `@rpath/${name}`, bundled]);
			bundleDylibs(b, bundled, main, frameworks);
		}
		if (dep != `@rpath/${name}`) { ran("/usr/bin/install_name_tool", ["-change", dep, `@rpath/${name}`, image]); }
	}
}

function infoPlist(b: Bundle): string {
	const entry = (key: string, value: string): string => `\t<key>${key}</key>\n\t<string>${value}</string>\n`;
	return '<?xml version="1.0" encoding="UTF-8"?>\n' +
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n' +
		'<plist version="1.0">\n<dict>\n' +
		entry("CFBundleName", b.name) + entry("CFBundleDisplayName", b.name) + entry("CFBundleIdentifier", b.bundleId) +
		entry("CFBundleExecutable", b.executableName) + entry("CFBundlePackageType", "APPL") +
		entry("CFBundleVersion", b.version) + entry("CFBundleShortVersionString", b.version) +
		entry("LSMinimumSystemVersion", "11.0") +
		entry("NSMicrophoneUsageDescription", `${b.name} needs the microphone to record audio.`) +
		entry("NSCameraUsageDescription", `${b.name} needs the camera to show video and take pictures.`) +
		(b.icon != "" ? entry("CFBundleIconFile", "AppIcon") : "") +
		"\t<key>NSHighResolutionCapable</key>\n\t<true/>\n</dict>\n</plist>\n";
}

function codesigned(identity: string, path: string): void {
	ran("/usr/bin/codesign", ["--force", "--sign", identity, "--timestamp=none", path]);
}

function made(b: Bundle): void {
	const contents = `${b.app}/Contents`;
	const main = `${contents}/MacOS/${b.executableName}`;
	const frameworks = `${contents}/Frameworks`;
	const resources = `${contents}/Resources`;
	const _old = removeAll(b.app);
	if (!ensureDir(`${contents}/MacOS`).ok || !copyFile(b.binary, main).ok || !chmod(main, 0o755).ok) {
		throw new Error(`cannot place ${b.binary} at ${main}`);
	}
	bundleDylibs(b, main, main, frameworks);
	const dylibs = exists(frameworks) ? lines(ran("/bin/ls", [frameworks])).map((n: string): string => `${frameworks}/${n}`) : [];
	for (const image of [main, ...dylibs]) {
		for (const rpath of absoluteRpathsOf(image)) { ran("/usr/bin/install_name_tool", ["-delete_rpath", rpath, image]); }
	}
	if (!ensureDir(resources).ok) { throw new Error(`cannot create ${resources}`); }
	if (b.icon != "" && !copyFile(b.icon, `${resources}/AppIcon.icns`).ok) { throw new Error(`cannot copy ${b.icon}`); }
	const views = b.viewFiles != "" ? viewResources(b.viewFiles, b.roots) : [];
	const copied = views.map((p: Placed): string => p.from.replaceAll(" ", "\\ ")).join(" \\\n  ");
	if (b.depfile != "" && !writeFile(b.depfile, `bundle: ${copied}\n`).ok) { throw new Error(`cannot write ${b.depfile}`); }
	for (const placed of [...b.resources, ...views]) {
		if (!ensureDir(dirname(`${resources}/${placed.to}`)).ok) { throw new Error(`cannot create ${resources}/${placed.to}`); }
		ran("/usr/bin/ditto", [placed.from, `${resources}/${placed.to}`]);
	}
	for (const file of b.written) {
		if (!writeFile(`${resources}/${file.to}`, file.from).ok) { throw new Error(`cannot write ${resources}/${file.to}`); }
	}
	if (!writeFile(`${contents}/Info.plist`, infoPlist(b)).ok) { throw new Error(`cannot write ${contents}/Info.plist`); }
	for (const dylib of dylibs) { codesigned(b.identity, dylib); }
	codesigned(b.identity, b.app);
	ran("/usr/bin/codesign", ["--verify", "--deep", "--strict", b.app]);
	if (b.checkViews) { viewsSelfContained(b.app, main, resources); }
}

const USAGE = "macBundle <app> --name N --id ID --version V --exe E --identity I [--sdl3 DIR] --binary F [--icon F] " +
	"[--resource FROM TO]... [--written TO TEXT]... [--view-files RULE (--root DIR TO)... --check-views] [--depfile RULE]";

function parsed(args: string[]): Bundle {
	const b: Bundle = {
		app: args[0], name: "", bundleId: "", version: "", executableName: "", identity: "", sdl3Prefix: "",
		binary: "", icon: "", resources: [], written: [], viewFiles: "", roots: [], checkViews: false, depfile: "",
	};
	let i = 1;
	const next = (flag: string): string => {
		if (i >= args.length) { throw new Error(`${flag} needs a value: ${USAGE}`); }
		i += 1;
		return args[i - 1];
	};
	while (i < args.length) {
		const flag = args[i];
		i += 1;
		if (flag == "--name") { b.name = next(flag); }
		else if (flag == "--id") { b.bundleId = next(flag); }
		else if (flag == "--version") { b.version = next(flag); }
		else if (flag == "--exe") { b.executableName = next(flag); }
		else if (flag == "--identity") { b.identity = next(flag); }
		else if (flag == "--sdl3") { b.sdl3Prefix = next(flag); }
		else if (flag == "--binary") { b.binary = next(flag); }
		else if (flag == "--icon") { b.icon = next(flag); }
		else if (flag == "--resource") { b.resources.push({ from: next(flag), to: next(flag) }); }
		else if (flag == "--written") { b.written.push({ to: next(flag), from: next(flag) }); }
		else if (flag == "--view-files") { b.viewFiles = next(flag); }
		else if (flag == "--root") { b.roots.push({ from: next(flag), to: next(flag) }); }
		else if (flag == "--check-views") { b.checkViews = true; }
		else if (flag == "--depfile") { b.depfile = next(flag); }
		else { throw new Error(`unknown argument ${flag}: ${USAGE}`); }
	}
	const required = (flag: string, value: string): void => {
		if (value == "") { throw new Error(`missing ${flag}: ${USAGE}`); }
	};
	required("--name", b.name);
	required("--id", b.bundleId);
	required("--version", b.version);
	required("--exe", b.executableName);
	required("--identity", b.identity);
	required("--binary", b.binary);
	return b;
}

function main(): int32 {
	if (argv.length < 2) { console.error(USAGE); return 2; }
	try {
		made(parsed(argv.slice(1)));
	} catch (e) {
		console.error(`macBundle: ${(e as Error).message}`);
		return 1;
	}
	return 0;
}

exit(main());
