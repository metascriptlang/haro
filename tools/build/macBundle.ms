import { BuildNode, LazyPath, option, step } from "std/build";
import { chmod, copyFile, ensureDir, exists, realpath, removeAll, writeFile } from "std/fs";
import { basename, dirname } from "std/fs/path";
import { lines, ran } from "./process";

const sdl3Prefix = option("sdl3Prefix", "the SDL3_PREFIX used to link SDL3 outside Homebrew (macOS bundle)");

export interface Placed {
	from: string;
	to: string;
}

export interface MacBundle {
	name: string;
	bundleId: string;
	version: string;
	executableName: string;
	binary: LazyPath;
	app: LazyPath;
	icon: LazyPath | null;
	resources: () => Placed[];
	written: Placed[];
	identity: string;
	after: BuildNode[];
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

function located(dep: string, images: string[]): string {
	if (sdl3Prefix !== null && basename(dep) == "libSDL3.0.dylib") {
		// -lSDL3 opens the unversioned linker name, not the install name it records.
		const linked = `${sdl3Prefix}/lib/libSDL3.dylib`;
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

function infoPlist(b: MacBundle): string {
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
		(b.icon !== null ? entry("CFBundleIconFile", "AppIcon") : "") +
		"\t<key>NSHighResolutionCapable</key>\n\t<true/>\n</dict>\n</plist>\n";
}

function codesigned(identity: string, path: string): void {
	ran("/usr/bin/codesign", ["--force", "--sign", identity, "--timestamp=none", path]);
}

function made(b: MacBundle): void {
	const app = b.app.resolved();
	const contents = `${app}/Contents`;
	const main = `${contents}/MacOS/${b.executableName}`;
	const frameworks = `${contents}/Frameworks`;
	const resources = `${contents}/Resources`;
	const _old = removeAll(app);
	if (!ensureDir(`${contents}/MacOS`).ok || !copyFile(b.binary.resolved(), main).ok || !chmod(main, 0o755).ok) {
		throw new Error(`cannot place ${b.binary.resolved()} at ${main}`);
	}
	bundleDylibs(main, main, frameworks);
	const dylibs = exists(frameworks) ? lines(ran("/bin/ls", [frameworks])).map((n: string): string => `${frameworks}/${n}`) : [];
	for (const image of [main, ...dylibs]) {
		for (const rpath of absoluteRpathsOf(image)) { ran("/usr/bin/install_name_tool", ["-delete_rpath", rpath, image]); }
	}
	if (!ensureDir(resources).ok) { throw new Error(`cannot create ${resources}`); }
	const icon = b.icon;
	if (icon !== null && !copyFile(icon.resolved(), `${resources}/AppIcon.icns`).ok) { throw new Error(`cannot copy ${icon.resolved()}`); }
	for (const placed of b.resources()) {
		if (!ensureDir(dirname(`${resources}/${placed.to}`)).ok) { throw new Error(`cannot create ${resources}/${placed.to}`); }
		ran("/usr/bin/ditto", [placed.from, `${resources}/${placed.to}`]);
	}
	for (const file of b.written) {
		if (!writeFile(`${resources}/${file.to}`, file.from).ok) { throw new Error(`cannot write ${resources}/${file.to}`); }
	}
	if (!writeFile(`${contents}/Info.plist`, infoPlist(b)).ok) { throw new Error(`cannot write ${contents}/Info.plist`); }
	for (const dylib of dylibs) { codesigned(b.identity, dylib); }
	codesigned(b.identity, app);
	ran("/usr/bin/codesign", ["--verify", "--deep", "--strict", app]);
}

export function macBundle(b: MacBundle): BuildNode {
	return step({ description: `${b.name}.app`, inputs: b.after, make: (): void => { made(b); } });
}
