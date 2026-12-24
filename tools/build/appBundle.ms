import {
	BuildNode, LazyPath, addArgs, addDepFileOutputArg, addFileArg, fail, getEmittedBin, option, resolved, runArtifact, step,
	systemCommand,
} from "std/build";
import { exists, readDir } from "std/fs";
import { text } from "./git";
import { hostOs, hostPlatform } from "./host";
import { BundleViews, Bundled, Placed, Written, macBundle } from "./macBundle";
import { window } from "./programs";
import { version } from "./release";
import { repoPath, root } from "./repo";
import { conpty, macServer, metascript, serverFolder, serverInstall, signIdentity, versionText } from "./serverBundle";
import { WindowsBundled, deliveredFolder, windowsBundle } from "./windowsBundle";

const previewDir = option("previewDir", "the folder preview copies Haro-<commit> into (macOS, Windows)");

// The servers this app carries: the one this graph bundles, and each other platform's server of the same
// version that a build on that platform left in out/haro-server.
function serversOfThisVersion(bundled: LazyPath): Placed[] {
	const found: Placed[] = [
		{ from: bundled, to: `servers/${hostPlatform}/Haro Server.app` },
		{ from: versionText, to: `servers/${hostPlatform}/version` },
	];
	const built = `${root}/out/haro-server`;
	for (const entry of exists(built) ? readDir(built) : []) {
		const name = entry.endsWith("/") ? entry.slice(0, entry.length - 1) : entry;
		if (name == hostPlatform || name.startsWith("macos-") || text(`${built}/${name}/version`) != version) { continue; }
		found.push({ from: repoPath(`out/haro-server/${name}`), to: `servers/${name}` });
	}
	return found;
}

const resources: Placed[] = [{ from: repoPath("assets"), to: "assets" }, ...metascript];
const written: Written[] = [{ to: "assets/haro/build.ms", text: 'const config = { deps: { "neon": "file:../../neon" } };\nexport default config;\n' }];

// What views.ms can reach, as the built window reads it to build a views.ms importing every haro module.
const viewFiles = runArtifact(window, ["--view-files"], { description: "the files views.ms reads" });
const views: BundleViews = {
	files: viewFiles.addDepFileOutputArg("views.d"),
	roots: [
		{ dir: root, to: "haro" },
		...["neon", "void", "yoga", "ion", "pulse"].map((name: string) =>
			({ dir: repoPath(`../${name}`).resolved(), to: name })),
	],
};

const macApp: Bundled | null = macServer === null ? null : macBundle({
	name: "Haro",
	bundleId: "dev.haro.terminal",
	version,
	executableName: "haro",
	binary: window.getEmittedBin(),
	installSubdir: "app/Haro.app",
	icon: repoPath("assets/icon.icns"),
	resources: [...resources, ...serversOfThisVersion(macServer.app)],
	written,
	identity: signIdentity,
	views,
});

const windowsApp: WindowsBundled | null = hostOs != "windows" ? null : windowsBundle({
	name: "Haro",
	binary: window.getEmittedBin(),
	beside: conpty.map((f: Placed): LazyPath => f.from),
	resources: [
		...resources,
		...serverFolder.map((p: Placed): Placed => ({ from: p.from, to: `servers/${hostPlatform}/${p.to}` })),
	],
	written,
	views,
});

export const app: BuildNode = macApp !== null ? macApp.installed
	: windowsApp !== null ? windowsApp.installed
	: step({ description: "haro (no app bundle on Linux yet)", inputs: [serverInstall] });

function previewed(): BuildNode {
	if (previewDir === null) { return fail("preview needs -DpreviewDir=<folder>, for example -DpreviewDir=$HOME/Desktop"); }
	const name = `${repoPath(previewDir).resolved()}/Haro-${version.slice(0, 7)}`;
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

export const preview = previewed();
