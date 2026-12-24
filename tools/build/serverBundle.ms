import {
	BuildNode, LazyPath, addCopyFile, add, getEmittedBin, installDirectory, installFile, option, step, writeFiles,
} from "std/build";
import { hostOs, hostPlatform } from "./host";
import { Bundled, Placed, macBundle } from "./macBundle";
import { server } from "./programs";
import { version } from "./release";
import { repoPath } from "./repo";
import { compilerCHeaders, std } from "./toolchain";

export const signIdentity = option("signIdentity", "codesign identity for Haro and Haro Server (macOS)", "-");
export const versionText: LazyPath = writeFiles().add("version", `${version}\n`);

export const metascript: Placed[] = [
	{ from: std, to: "metascript/std" },
	{ from: compilerCHeaders, to: "metascript/src/module/cparse/include" },
];

export const conpty: Placed[] = ["conpty.dll", "OpenConsole.exe"].map((name: string): Placed =>
	({ from: repoPath(`vendor/conpty/x64/${name}`), to: name }));

const dir = `haro-server/${hostPlatform}`;
const resources: Placed[] = [
	...["shell", "agents", "haro"].map((name: string): Placed =>
		({ from: repoPath(`assets/${name}`), to: `assets/${name}` })),
	...metascript,
];

// The server's own files on Linux and Windows; on macOS they are its app bundle.
const files: Placed[] = [
	{ from: server.getEmittedBin(), to: hostOs == "windows" ? "haro-server.exe" : "haro-server" },
	...(hostOs == "windows" ? conpty : []),
];

export const serverFolder: Placed[] = [...files, ...resources, { from: versionText, to: "version" }];

export const macServer: Bundled | null = hostOs != "macos" ? null : macBundle({
	name: "Haro Server",
	bundleId: "dev.haro.server",
	version,
	executableName: "haro-server",
	binary: server.getEmittedBin(),
	installSubdir: `${dir}/Haro Server.app`,
	icon: null,
	resources,
	written: [],
	identity: signIdentity,
	views: null,
});

function installed(): BuildNode {
	const versionFile = installFile(versionText, `${dir}/version`);
	if (macServer !== null) { return step({ description: "Haro Server.app", inputs: [macServer.installed, versionFile] }); }
	return step({
		description: "haro-server",
		inputs: [
			...files.map((f: Placed): BuildNode => installFile(writeFiles().addCopyFile(f.from, f.to), `${dir}/${f.to}`)),
			...resources.map((r: Placed): BuildNode => installDirectory({ source: r.from, installSubdir: `${dir}/${r.to}` })),
			versionFile,
		],
	});
}

export const serverInstall = installed();
