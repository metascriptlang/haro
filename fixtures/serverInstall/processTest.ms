import { chmod, ensureDir, exists, mkdirExclusive, readDir, readFile, realpath, removeAll, symlink, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { ChildProcess, ChildStream, env, spawn } from "std/process";
import { ServerLink, attach } from "../../src/client/link";
import { run } from "../../src/client/serverProcess";
import { platformOf, serverIn } from "../../src/client/localServer";
import { versionOf } from "../../src/client/serverVersion";
import { resourceRootOf } from "../../src/server/commands/resources";
import { Message, MessageKind } from "../../src/server/protocol";
import { connectToUnix } from "../../src/server/transport";
import { Axis, PaneId } from "../../src/workspace/tree";
import { CommandKind, EventKind } from "../../src/workspace/workspace";

const RESOURCES = ["assets/shell/probe", "assets/haro/probe", "metascript/std/probe"];

function artifact(key: string): string {
	const path = env.get(key);
	if (path == "") { throw new Error(`${key} missing: run msc build serverInstallCheck`); }
	return path;
}

function isolated(root: string, home: string, args: string[]): string[] {
	return ["/usr/bin/env", `HOME=${home}`, `HARO_SOCKET=${join(root, "probe.sock")}`, ...args];
}

async function command(args: string[]): Promise<string> {
	const r = await run(args);
	if (!r.ok) { throw new Error(r.error); }
	if (r.value.code != 0) { throw new Error(`${args[0]} exited ${r.value.code}: ${r.value.err}`); }
	return r.value.out.trim();
}

async function payload(carried: string, variant: string, source: string = artifact(`HARO_INSTALL_CANDIDATE_${variant}`)): Promise<void> {
	let root = carried;
	let executable = join(carried, "haro-server");
	when (macos) {
		const app = join(carried, "Haro Server.app");
		executable = join(app, "Contents/MacOS/haro-server");
		root = join(app, "Contents/Resources");
		if (!ensureDir(join(app, "Contents")).ok) { throw new Error("cannot create fixture app"); }
		const plist = '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>haro-server</string><key>CFBundleIdentifier</key><string>dev.haro.server</string></dict></plist>';
		if (!writeFile(join(app, "Contents/Info.plist"), plist).ok) { throw new Error("cannot write fixture plist"); }
	}
	if (!ensureDir(dirname(executable)).ok) { throw new Error("cannot create fixture directory"); }
	const _copied = await command(["/bin/cp", source, executable]);
	if (!chmod(executable, 0o755).ok) { throw new Error("cannot make fixture executable"); }
	for (const file of RESOURCES) {
		const path = join(root, file);
		if (!ensureDir(dirname(path)).ok || !writeFile(path, variant).ok) {
			throw new Error(`cannot create resource ${file}`);
		}
	}
	const version = versionOf(await command([source, "version"]));
	if (version === null || !writeFile(join(carried, "version"), version.build).ok) {
		throw new Error("cannot write fixture version");
	}
	when (macos) {
		const signed = await command(["/usr/bin/codesign", "--force", "--sign", "-", join(carried, "Haro Server.app")]);
	}
}

async function line(child: ChildProcess): Promise<string> {
	let text = "";
	const began = performance.now();
	while (performance.now() - began < 5000) {
		const got = child.read(ChildStream.Stdout, 0);
		if (got.ok) {
			text += got.value.data;
			if (text.includes("\n")) { return text.trim(); }
			if (got.value.ended) { break; }
		}
		await sleepAsync(1);
	}
	throw new Error(`fixture did not provide a line: ${text}`);
}

function fileText(path: string): string {
	const r = readFile(path);
	if (!r.ok) { throw new Error(`cannot read ${path}`); }
	return r.value;
}

test "real CLI installs repeated same-build images without losing the old process or resources" {
	const tmp = join(tmpDir(), `haro-real-cli-${Date.now()}`);
	assert mkdirExclusive(tmp).ok;
	defer removeAll(tmp);
	const root = realpath(tmp);
	const carried = join(root, "carried");
	const home = join(root, "đường dẫn");
	const target = join(home, ".haro");
	const cli = artifact("HARO_INSTALL_CLI");
	const bin = join(target, "bin/haro-server");
	await payload(carried, "A");
	const relative = await command(isolated(root, home, [
		"/bin/sh", "-c", 'cd "$1" && shift && exec "$@"', "sh", root,
		cli, "install", "carried", "đường dẫn/.haro",
	]));
	assert relative == bin, `relative install returned ${relative}, expected ${bin}`;
	assert (await command([bin, "marker"])) == "A";
	const firstPhysical = realpath(bin);
	when (macos) {
		assert firstPhysical == join(target, "active/Haro Server.app/Contents/MacOS/haro-server");
	}
	const child = spawn(bin, ["linger"]);
	assert child.ok, child.ok ? "" : child.error.message;
	const live = child.value;
	defer live.close();
	const ready = await line(live);
	assert ready == `READY ${live.pid} A`, ready;
	for (const variant of ["B", "A"]) {
		await payload(carried, variant);
		assert (await command(isolated(root, home, [cli, "install", carried, target]))) == bin;
		assert (await command([bin, "marker"])) == variant;
		const resourceRoot = resourceRootOf(realpath(bin), "missing-resource-root");
		for (const file of RESOURCES) { assert fileText(join(resourceRoot, file)) == variant; }
		when (macos) { assert realpath(bin) == firstPhysical; }
	}
	const written = live.write("!", 1000);
	assert written.ok;
	assert (await line(live)) == `STILL ${live.pid} A`;
	const ended = live.wait(5000);
	assert ended.ok && ended.value.code == 0;
	let oldImages: int32 = 0;
	for (const entry of readDir(join(target, "versions"))) {
		const image = serverIn(join(join(target, "versions"), entry));
		if (exists(image)) {
			const marker = await command([image, "marker"]);
			assert marker == "A" || marker == "B";
			oldImages += 1;
		}
	}
	assert oldImages >= 2;
	const prior = realpath(bin);
	await payload(carried, "B");
	assert writeFile(serverIn(carried), "invalid executable").ok;
	const bad = await run(isolated(root, home, [cli, "install", carried, target]));
	assert bad.ok && bad.value.code == 1;
	assert realpath(bin) == prior;
	assert (await command([bin, "marker"])) == "A";
	const empty = await run(isolated(root, home, [cli, "install", carried, ""]));
	assert empty.ok && empty.value.code == 2;
	assert !exists(join(root, "probe.sock"));
	console.log(`CLI witness: canonical=${bin}, retained=${oldImages}, live pid=${live.pid} unchanged, invalid=1, empty=2`);
}

test "localServer carrier override still returns a canonical executable that survives source deletion" {
	const root = join(tmpDir(), `haro-real-local-${Date.now()}`);
	assert mkdirExclusive(root).ok;
	defer removeAll(root);
	const home = join(root, "đường dẫn/isolated-home");
	const servers = join(root, "servers");
	const platform = platformOf(await command(["uname", "-sm"]));
	assert platform !== null;
	const carried = join(servers, platform);
	const bin = join(home, ".haro/bin/haro-server");
	const harness = artifact("HARO_INSTALL_LOCAL");
	for (const variant of ["A", "B"]) {
		await payload(carried, variant);
		const got = await command(isolated(root, home, [`HARO_SERVERS=${servers}`, harness, home]));
		assert got == bin, `returned ${got}, expected ${bin}`;
		assert (await command([bin, "marker"])) == variant;
		const resourceRoot = resourceRootOf(realpath(bin), "missing-resource-root");
		for (const file of RESOURCES) { assert fileText(join(resourceRoot, file)) == variant; }
	}
	assert removeAll(servers).ok;
	assert (await command([bin, "marker"])) == "B";
	console.log(`local witness: override returned canonical=${bin}, latest=B still executable after carrier deletion`);
}

async function until(ready: () => boolean): Promise<boolean> {
	const began = performance.now();
	while (!ready() && performance.now() - began < 5000) { await sleepAsync(10); }
	return ready();
}

test "local connect installs a control binary that moves focus on the running server" {
	const root = realpath(tmpDir()) + `/haro-c-${Date.now()}`;
	assert mkdirExclusive(root).ok;
	defer removeAll(root);
	const home = join(root, "isolated-home");
	assert ensureDir(home).ok;
	const bin = join(home, ".haro/bin/haro-server");
	const cli = artifact("HARO_INSTALL_CLI");
	const connector = join(root, "connect");
	const _copied = await command(["/bin/cp", artifact("HARO_INSTALL_LOCAL"), connector]);
	assert chmod(connector, 0o755).ok;
	const platform = platformOf(await command(["uname", "-sm"]));
	assert platform !== null;
	const servers = join(root, "servers");
	await payload(join(servers, platform), "connect", cli);
	const envArgs = isolated(root, home, ["HARO_SERVERS=", "SHELL=/bin/sh"]);
	const server = spawn(envArgs[0], [...envArgs.slice(1), cli, "run"]);
	assert server.ok;
	const child = server.value;
	defer child.close();
	try {
		const socket = join(root, "probe.sock");
		assert await until((): boolean => exists(socket));
		assert !exists(bin);
		const status = [...envArgs, cli, "status"];
		assert (await command(status)).includes(`pid ${child.pid}\n`);
		const connect = [...envArgs, connector, home, "connect"];
		assert (await command(connect)) == bin;
		assert (await command([bin, "version"])) == (await command([cli, "version"]));
		assert removeAll(servers).ok;
		const again = await run(connect);
		assert again.ok && again.value.code == 0 && again.value.err == "";
		assert again.value.out.trim() == bin;
		const connected = await connectToUnix(socket, 2000);
		assert connected.ok;
		defer connected.value.close();
		const link = new ServerLink(connected.value);
		link.begin();
		const attached = await attach(link, "", 80, 24, 5000);
		assert attached.ok;
		const first = 1 as PaneId;
		const second = 2 as PaneId;
		let focused = first;
		link.listen((messages: Message[]): void => {
			for (const m of messages) {
				if (m.kind == MessageKind.Event && m.event.kind == EventKind.FocusChanged) {
					focused = m.event.pane;
				}
			}
		}, (_why: string): void => {});
		link.command({ kind: CommandKind.Split, pane: first, axis: Axis.SideBySide, before: false });
		assert await until((): boolean => focused == second);
		const _moved = await command([...envArgs, bin, "focus", "left", "--pane", "2"]);
		assert await until((): boolean => focused == first), "focus CLI exited before moving focus";
		assert (await command(status)).includes(`pid ${child.pid}\n`);
		console.log(`local connect witness: installed and reused canonical binary; moved focus on unchanged pid ${child.pid}`);
	} finally {
		const _stopped = await run([...envArgs, cli, "stop"]);
		const ended = child.wait(3000);
		if (!ended.ok) { const _killed = child.kill(); }
	}
}

const SSH_FIXTURE = `#!/bin/sh
set -e
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
[ "$#" -eq 3 ] && [ "$2" = fixture ] && [ -n "$HARO_INSTALL_REMOTE_HOME" ] || exit 2
HOME="$HARO_INSTALL_REMOTE_HOME"
export HOME
case "$3" in
  *' proxy') exit 0;;
esac
exec /bin/sh -c "$3"
`;

test "ssh uploads the full carrier and invokes its real installer without touching the old image" {
	const root = join(tmpDir(), `haro-ssh-install-${Date.now()}`);
	assert mkdirExclusive(root).ok;
	defer removeAll(root);
	const clientHome = join(root, "isolated-home");
	const remoteHome = join(root, "đường dẫn/remote");
	const remoteDir = join(remoteHome, ".haro");
	const bin = join(remoteDir, "bin/haro-server");
	const old = join(remoteDir, "server/previous/haro-server");
	const cli = artifact("HARO_INSTALL_CLI");
	const version = versionOf(await command([cli, "version"]));
	assert version !== null;
	const oldScript = `#!/bin/sh\nprintf '%s\\n' 'haro-server previous protocol ${version.protocol} vt fixture'\n`;
	assert ensureDir(dirname(old)).ok && writeFile(old, oldScript).ok && chmod(old, 0o755).ok;
	assert ensureDir(dirname(bin)).ok && symlink(old, bin).ok;
	const platform = platformOf(await command(["uname", "-sm"]));
	assert platform !== null;
	const servers = join(root, "servers");
	await payload(join(servers, platform), "ssh", cli);
	const fakeSsh = join(root, "bin/ssh");
	assert ensureDir(dirname(fakeSsh)).ok && writeFile(fakeSsh, SSH_FIXTURE).ok && chmod(fakeSsh, 0o755).ok;
	const _sent = await command(isolated(root, clientHome, [
		`PATH=${dirname(fakeSsh)}:${env.get("PATH")}`,
		`HARO_SERVERS=${servers}`, `HARO_INSTALL_REMOTE_HOME=${remoteHome}`,
		artifact("HARO_INSTALL_LOCAL"), clientHome, "ssh",
	]));
	assert (await command([bin, "version"])) == (await command([cli, "version"]));
	assert fileText(old) == oldScript;
	assert readDir(remoteDir).every((entry: string): boolean => !entry.startsWith(".upload-"));
	assert removeAll(servers).ok;
	const resourceRoot = resourceRootOf(realpath(bin), "missing-resource-root");
	for (const file of RESOURCES) { assert fileText(join(resourceRoot, file)) == "ssh"; }
	assert !exists(join(root, "probe.sock"));
	console.log(`ssh install witness: canonical=${bin}, old image retained, carrier and extraction absent`);
}
