import { chmod, ensureDir, readDir, readFile, removeAll, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { env } from "std/process";
import { MAX_SCREEN_BYTES, ScreenFormat } from "../server/protocol";
import { DelayRelay, close as closeRelay, delayed, relay } from "../server/delayRelay";
import { Server, start, stop } from "../server/serve";
import { vtBuild } from "../vt/snapshot";
import { writeText } from "../vt/vt";
import { PaneId } from "../workspace/tree";
import { CommandKind } from "../workspace/workspace";
import { DialError, Failure, linkTo } from "./link";
import { FakeServer, startFake } from "./fakeServer";
import { HARO_BUILD } from "../server/buildVersion";
import { serverPath } from "../server/paths";
import { versionLine } from "./serverVersion";
import { NEEDS_KEY, sshDial } from "./ssh";

const EXECUTABLE: int32 = 0o755;
const PLATFORMS: string[] = ["linux-x64", "linux-arm64", "macos-arm64", "macos-x64"];
const RIG_ENV = ["HOME", "PATH", "FAKE_REMOTES", "FAKE_SOCKET", "HARO_SERVERS"];

const FAKE_SSH = `#!/bin/sh
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done
shift
host="$1"
shift
case "$host" in
needs-password)
	echo "me@needs-password: Permission denied (publickey,password)." >&2
	exit 255;;
unreachable)
	echo "ssh: connect to host unreachable port 22: Connection refused" >&2
	exit 255;;
esac
HOME="$FAKE_REMOTES/$host"
export HOME
mkdir -p "$HOME"
cd "$HOME" || exit 1
exec /bin/sh -c "$*"
`;

const BRIDGE = `import os, socket, sys, threading
s = socket.socket(socket.AF_UNIX)
s.connect(os.environ["FAKE_SOCKET"])
def up():
    while True:
        d = os.read(0, 65536)
        if not d:
            s.shutdown(socket.SHUT_WR)
            return
        s.sendall(d)
threading.Thread(target=up, daemon=True).start()
while True:
    d = s.recv(65536)
    if not d:
        break
    os.write(1, d)
`;

let rigs: int32 = 0;

interface Rig {
	dir: string;
	servers: string;
	remotes: string;
	fake: FakeServer;
	uploads: int32;
	previous: string[];
}

function must(ok: boolean, what: string): void {
	if (!ok) { throw new Error(`ssh rig: ${what}`); }
}

function written(path: string, text: string): void {
	must(writeFile(path, text).ok && chmod(path, EXECUTABLE).ok, `writing ${path}`);
}

function serverScript(line: string, bridge: string): string {
	return `#!/bin/sh\ncase "$1" in\nversion) echo "${line}";;\n` +
		`install) [ "$3" = "$HOME/.haro" ] || exit 2; ` +
		`if [ -f "$2/reject" ]; then echo 'fixture refused the image'; exit 1; fi; ` +
		`mkdir -p "$3/bin" && cp "$2/haro-server" "$3/bin/haro-server";;\n` +
		`proxy) exec python3 '${bridge}';;\n*) exit 2;;\nesac\n`;
}

function rig(shipped: boolean): Rig {
	rigs += 1;
	const dir = join(tmpDir(), `haro-ssh-${Date.now()}-${rigs}`);
	const bin = join(dir, "bin");
	const servers = join(dir, "servers");
	const remotes = join(dir, "remotes");
	for (const d of [bin, servers, remotes]) { must(ensureDir(d).ok, d); }
	written(join(bin, "ssh"), FAKE_SSH);
	const bridge = join(dir, "bridge.py");
	must(writeFile(bridge, BRIDGE).ok, bridge);
	if (shipped) {
		for (const p of PLATFORMS) {
			must(ensureDir(join(servers, p)).ok, p);
			written(join(join(servers, p), "haro-server"), serverScript(versionLine("test"), bridge));
		}
	}
	const socket = join(dir, "s.sock");
	const fake = startFake(socket, ScreenFormat.VtBytes);
	if (!fake.ok) { throw new Error(`the fake server did not listen: ${fake.error.toString()}`); }
	const _tab = fake.value.apply({ kind: CommandKind.NewTab });
	fake.value.paneOf(1 as PaneId)?.vt.writeText("over-ssh\r\n");
	const previous = RIG_ENV.map((key: string): string => env.get(key));
	const _clientHome = env.set("HOME", join(dir, "client"));
	const _p = env.set("PATH", `${bin}:${env.get("PATH")}`);
	const _r = env.set("FAKE_REMOTES", remotes);
	const _s = env.set("FAKE_SOCKET", socket);
	const _h = env.set("HARO_SERVERS", servers);
	return { dir: dir, servers: servers, remotes: remotes, fake: fake.value, uploads: 0, previous };
}

function installed(r: Rig, host: string): string {
	return join(join(r.remotes, host), serverPath());
}

function preinstall(r: Rig, host: string, script: string): void {
	const path = installed(r, host);
	must(ensureDir(dirname(path)).ok, path);
	written(path, script);
}

function answering(r: Rig, line: string): string {
	return serverScript(line, join(r.dir, "bridge.py"));
}

function extractionCleaned(r: Rig, host: string): boolean {
	return readDir(dirname(dirname(installed(r, host)))).every((name: string): boolean => !name.startsWith(".upload-"));
}

function done(r: Rig): void {
	r.fake.close();
	const _removed = removeAll(r.dir);
	for (let i = 0; i < RIG_ENV.length; i++) {
		const _restore = r.previous[i] == "" ? env.delete(RIG_ENV[i]) : env.set(RIG_ENV[i], r.previous[i]);
	}
}

async function attachedOver(r: Rig, host: string): Promise<Result<string, DialError>> {
	const got = await linkTo(sshDial(host), (): void => { r.uploads += 1; }, vtBuild(), 80, 24, 10000);
	if (!got.ok) { return Result.err(got.error); }
	const screens = got.value.attached.screens.length;
	got.value.link.detach();
	return Result.ok(`${got.value.attached.layout.tabs.length} tab ${screens} screen`);
}

test "a host whose server answers the version attaches over ssh without an upload" {
	const r = rig(true);
	defer done(r);
	preinstall(r, "present", answering(r, versionLine("test")));
	const got = await attachedOver(r, "present");
	assert got.ok, got.ok ? "" : got.error.why;
	if (got.ok) { assert got.value == "1 tab 1 screen", got.value; }
	assert r.uploads == 0;
}

test "a host without the server installs the upload at the canonical path, then attaches" {
	const r = rig(true);
	defer done(r);
	const got = await attachedOver(r, "bare");
	assert got.ok, got.ok ? "" : got.error.why;
	assert r.uploads == 1;
	const shipped = readFile(installed(r, "bare"));
	assert shipped.ok && shipped.value.includes(versionLine("test"));
	assert extractionCleaned(r, "bare");
}

test "a refused upload leaves a stale server and does not offer a fresh shell" {
	const r = rig(true);
	defer done(r);
	const old = answering(r, "haro-server previous protocol 7 vt test");
	preinstall(r, "stale", old);
	for (const p of PLATFORMS) {
		assert writeFile(join(join(r.servers, p), "reject"), "").ok;
	}
	const got = await attachedOver(r, "stale");
	assert !got.ok && got.error.failure == Failure.Refused;
	assert !got.ok && got.error.why.includes("fixture refused the image");
	assert r.uploads == 1;
	const kept = readFile(installed(r, "stale"));
	assert kept.ok && kept.value == old;
	assert extractionCleaned(r, "stale");
}

test "a host whose server of this build speaks another protocol gets this one uploaded over it" {
	const r = rig(true);
	defer done(r);
	preinstall(r, "stale", answering(r, `haro-server ${HARO_BUILD} protocol 0 vt test`));
	const got = await attachedOver(r, "stale");
	assert got.ok, got.ok ? "" : got.error.why;
	assert r.uploads == 1;
	const now = readFile(installed(r, "stale"));
	assert now.ok && now.value.includes(versionLine("test"));
	assert extractionCleaned(r, "stale");
}

test "a host no shipped binary fits falls back to an ssh pane that keeps no session" {
	const r = rig(false);
	defer done(r);
	const got = await attachedOver(r, "elsewhere");
	assert !got.ok;
	if (!got.ok) {
		assert got.error.failure == Failure.Unkept, got.error.why;
		assert got.error.command.startsWith("'ssh' '-t'"), got.error.command;
		assert got.error.command.endsWith("'--' 'elsewhere'"), got.error.command;
	}
	assert r.uploads == 0;
}

test "a host that wants a password is refused, an unreachable one is offline" {
	const r = rig(true);
	defer done(r);
	const password = await attachedOver(r, "needs-password");
	assert !password.ok;
	if (!password.ok) {
		assert password.error.failure == Failure.Refused;
		assert password.error.why == NEEDS_KEY;
	}
	const gone = await attachedOver(r, "unreachable");
	assert !gone.ok;
	if (!gone.ok) {
		assert gone.error.failure == Failure.Offline;
		assert gone.error.why.includes("Connection refused"), gone.error.why;
	}
}

class Rtts { got: float64[] = []; }

test "a link dialed over ssh through a 100 ms relay measures a round trip of about 100 ms" {
	const r = rig(true);
	defer done(r);
	preinstall(r, "far", answering(r, versionLine("test")));
	const served = await Server.start({
		launch: { command: "sh", shellScripts: null, startIn: null, originCwd: false },
		socket: join(r.dir, "real.sock"),
		dividerCells: { cols: 1, rows: 1 },
		tailnet: null,
		screenLimit: MAX_SCREEN_BYTES,
		log: (line: string): void => {},
		kept: "",
		resumeAgents: false,
		resumeAfterMs: 0,
	});
	assert served.ok;
	const relayed = DelayRelay.relay(join(r.dir, "slow.sock"), join(r.dir, "real.sock"), delayed(100));
	assert relayed.ok;
	if (served.ok && relayed.ok) {
		const _s = env.set("FAKE_SOCKET", join(r.dir, "slow.sock"));
		const got = await linkTo(sshDial("far"), (): void => {}, vtBuild(), 80, 24, 10000);
		assert got.ok, got.ok ? "" : got.error.why;
		if (got.ok) {
			const rtts = new Rtts();
			got.value.link.measure((ms: float64): void => { rtts.got.push(ms); });
			const deadline = performance.now() + 5000;
			while (rtts.got.length < 2 && performance.now() < deadline) { await sleepAsync(20); }
			assert rtts.got.length >= 2;
			const rtt = got.value.link.rttMs ?? 0;
			assert rtt >= 100 && rtt < 250, `${rtt}`;
			got.value.link.detach();
		}
		relayed.value.closeRelay();
		served.value.stop(0);
		const _ended = await served.value.finished;
	}
}
