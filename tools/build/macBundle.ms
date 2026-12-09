import {
	BuildNode, LazyPath, Optimize, addArgs, addDepFileOutputArg, addFileArg, addPrefixedOutputDirectoryArg, executable, option,
	path, resolved, runArtifact, systemCommand,
} from "std/build";

const sdl3Prefix = option("sdl3Prefix", "the SDL3_PREFIX used to link SDL3 outside Homebrew (macOS bundle)");
const root = path("../..").resolved();
const bundler = executable({ entry: path("../macBundle.ms"), optimize: Optimize.ReleaseSafe });

export interface Placed {
	from: LazyPath;
	to: string;
}

export interface Written {
	to: string;
	text: string;
}

// The files `haro --view-files` reports, each placed under the bundle folder of the root it lies in.
export interface BundleViews {
	files: LazyPath;
	roots: { dir: string; to: string }[];
}

export interface MacBundle {
	name: string;
	bundleId: string;
	version: string;
	executableName: string;
	binary: LazyPath;
	installSubdir: string;
	icon: LazyPath | null;
	resources: Placed[];
	written: Written[];
	identity: string;
	views: BundleViews | null;
}

export interface Bundled {
	app: LazyPath;
	installed: BuildNode;
}

const REPLACED = 'rm -rf "$2" && mkdir -p "$(dirname "$2")" && /usr/bin/ditto "$1" "$2"';

// A copy of a signed bundle replaces the old one whole, because a file left from an older bundle breaks its seal.
export function installedBundle(app: LazyPath, dest: string, description: string): BuildNode {
	const installed = systemCommand(["/bin/sh", "-c", REPLACED, "_"], { description });
	installed.addFileArg(app);
	installed.addArgs([dest]);
	return installed;
}

export function macBundle(b: MacBundle): Bundled {
	const made = runArtifact(bundler, [], { description: `${b.name}.app` });
	const app = made.addPrefixedOutputDirectoryArg("", `${b.name}.app`);
	made.addArgs(["--name", b.name, "--id", b.bundleId, "--version", b.version, "--exe", b.executableName,
		"--identity", b.identity, "--sdl3", sdl3Prefix ?? "", "--binary"]);
	made.addFileArg(b.binary);
	const icon = b.icon;
	if (icon !== null) {
		made.addArgs(["--icon"]);
		made.addFileArg(icon);
	}
	for (const placed of b.resources) {
		made.addArgs(["--resource"]);
		made.addFileArg(placed.from);
		made.addArgs([placed.to]);
	}
	for (const file of b.written) { made.addArgs(["--written", file.to, file.text]); }
	const views = b.views;
	if (views !== null) {
		made.addArgs(["--view-files"]);
		made.addFileArg(views.files);
		for (const root of views.roots) { made.addArgs(["--root", root.dir, root.to]); }
		made.addArgs(["--check-views", "--depfile"]);
		made.addDepFileOutputArg("bundle.d");
	}
	return { app, installed: installedBundle(app, `${root}/out/${b.installSubdir}`, `install ${b.name}.app`) };
}
