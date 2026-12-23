import {
	BuildNode, LazyPath, Optimize, addArgs, addDepFileOutputArg, addFileArg, addPrefixedOutputDirectoryArg, describe, executable,
	installDirectory, path, runArtifact, setEnvironmentVariable, systemCommand,
} from "std/build";
import { BundleViews, Placed, Written } from "./macBundle";

const bundler = executable({ entry: path("../windowsBundle.ms"), optimize: Optimize.ReleaseSafe });

export interface WindowsBundle {
	name: string;
	binary: LazyPath;
	beside: LazyPath[];
	resources: Placed[];
	written: Written[];
	views: BundleViews;
}

export interface WindowsBundled {
	folder: LazyPath;
	installed: BuildNode;
}

export function windowsBundle(b: WindowsBundle): WindowsBundled {
	const made = runArtifact(bundler, [], { description: `${b.name} for Windows` });
	const folder = made.addPrefixedOutputDirectoryArg("", b.name);
	made.addArgs(["--exe", `${b.name}.exe`, "--binary"]);
	made.addFileArg(b.binary);
	for (const file of b.beside) {
		made.addArgs(["--beside"]);
		made.addFileArg(file);
	}
	for (const placed of b.resources) {
		made.addArgs(["--resource"]);
		made.addFileArg(placed.from);
		made.addArgs([placed.to]);
	}
	for (const file of b.written) { made.addArgs(["--written", file.to, file.text]); }
	made.addArgs(["--view-files"]);
	made.addFileArg(b.views.files);
	for (const root of b.views.roots) { made.addArgs(["--root", root.dir, root.to]); }
	made.addArgs(["--depfile"]);
	made.addDepFileOutputArg("bundle.d");
	return { folder, installed: installDirectory({ source: folder, installSubdir: `app/${b.name}` }) };
}

const DELIVERED = "$ErrorActionPreference = 'Stop'; " +
	"if (Test-Path $env:HARO_PREVIEW) { throw \"$env:HARO_PREVIEW exists; remove it or commit, so each preview names the commit it shows\" }; " +
	"Copy-Item -Recurse $env:HARO_BUNDLE $env:HARO_PREVIEW; Write-Output \"preview: $env:HARO_PREVIEW\"";

export function deliveredFolder(folder: LazyPath, dest: string): BuildNode {
	const delivered = systemCommand(["powershell", "-NoProfile", "-Command", DELIVERED]);
	delivered.describe(`preview ${dest}`);
	delivered.setEnvironmentVariable("HARO_BUNDLE", folder);
	delivered.setEnvironmentVariable("HARO_PREVIEW", dest);
	return delivered;
}
