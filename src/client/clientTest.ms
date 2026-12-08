import { removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { Connection, connectToUnix, listenUnix } from "../server/transport";
import { Message, MessageKind, OLDEST_PROTOCOL, PROTOCOL_VERSION, ScreenFormat } from "../server/protocol";
import { Vt, lines, update, writeText } from "../vt/vt";
import { vtBuild } from "../vt/snapshot";
import { seededVt } from "../pty/remote";
import { Axis, PaneId, panes } from "../workspace/tree";
import { CommandKind, EventKind } from "../workspace/workspace";
import { ServerLink, attach, attachFrom, smoothed } from "./link";
import { dialUnix } from "./connect";
import { FakeServer, startFake } from "./fakeServer";

const WAIT_MS: float64 = 10000;

let dirs: int32 = 0;

function freshPath(): string {
	dirs += 1;
	return join(join(tmpDir(), `haro-client-${Date.now()}-${dirs}`), "s.sock");
}

function cleanUp(path: string): void {
	const _removed = removeAll(path.slice(0, path.lastIndexOf("/")));
}

async function until(done: () => boolean): Promise<boolean> {
	const start = performance.now();
	while (!done()) {
		if (performance.now() - start > WAIT_MS) { return false; }
		await sleepAsync(2);
	}
	return true;
}

async function linked(path: string): Promise<ServerLink> {
	const got = await connectToUnix(path, 2000);
	if (!got.ok) { throw new Error(`no connection to ${path}`); }
	const link = new ServerLink(got.value);
	link.begin();
	return link;
}

function text(this vt: Vt): string {
	if (!vt.update().ok) { return "<update failed>"; }
	const got = vt.lines();
	return got.ok ? got.value.join("\n") : "<lines failed>";
}

function fakeWithTwoPanes(path: string, format: ScreenFormat): FakeServer {
	const fake = startFake(path, format);
	if (!fake.ok) { throw new Error(`the fake server did not listen: ${fake.error.toString()}`); }
	const f = fake.value;
	const _tab = f.apply({ kind: CommandKind.NewTab });
	const _split = f.apply({ kind: CommandKind.Split, pane: 1 as PaneId, axis: Axis.SideBySide, before: false });
	f.paneOf(1 as PaneId)?.vt.writeText("one-marker\r\n");
	f.paneOf(2 as PaneId)?.vt.writeText("two-marker\r\n");
	return f;
}

test "attaching reads the layout and one screen per pane, and each screen seeds the server's text" {
	for (const format of [ScreenFormat.Native, ScreenFormat.VtBytes]) {
		const path = freshPath();
		const fake = fakeWithTwoPanes(path, format);
		const link = await linked(path);
		const got = await attach(link, vtBuild(), 80, 24, 5000);
		assert got.ok;
		if (got.ok) {
			const a = got.value;
			assert a.layout.tabs.length == 1;
			assert a.layout.tabs[0].root.panes().length == 2;
			assert a.screens.length == 2;
			for (const s of a.screens) {
				assert s.seed.native == (format == ScreenFormat.Native);
				const vt = s.seed.seededVt();
				const server = fake.paneOf(s.pane)?.vt ?? null;
				assert vt.ok && server !== null;
				if (vt.ok && server !== null) {
					assert vt.value.text() == server.text();
					assert vt.value.text().includes(s.pane == (1 as PaneId) ? "one-marker" : "two-marker");
					vt.value.free();
				}
			}
		}
		link.detach();
		assert await until((): boolean => fake.byes == 1);
		fake.close();
		cleanUp(path);
	}
}

test "attaching to a server that hangs up ends with the reason instead of waiting" {
	const path = freshPath();
	const listener = listenUnix(path, {
		accepted: (c: Connection): void => { c.close(); },
		failed: (): void => {},
	});
	assert listener.ok;
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert !got.ok;
	if (!got.ok) { assert got.error.why == "the server closed the connection"; }
	if (listener.ok) { listener.value.close(); }
	cleanUp(path);
}


test "a window an older server refuses attaches again speaking that server's protocol, and its split still arrives" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path, ScreenFormat.Native);
	fake.onlySpeaks = OLDEST_PROTOCOL;
	const first = await connectToUnix(path, 2000);
	assert first.ok;
	if (!first.ok) { return; }
	const got = await attachFrom(first.value, dialUnix(path), (): void => {}, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const link = got.value.link;
	assert OLDEST_PROTOCOL < PROTOCOL_VERSION && link.version == OLDEST_PROTOCOL;
	assert got.value.attached.layout.tabs.length == 1;
	link.command({ kind: CommandKind.Split, pane: 2 as PaneId, axis: Axis.Stacked, before: false });
	assert await until((): boolean => fake.w.tabs[0].root.panes().length == 3);
	assert link.ended === null;
	link.detach();
	fake.close();
	cleanUp(path);
}

test "a window attaches to an older server whose layout carries pane contexts" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path, ScreenFormat.Native);
	fake.contexts = [{
		pane: 1 as PaneId, cwd: "/work", root: "/work", folder: "work", repo: "r", branch: "b",
		upstream: "", ahead: 0, behind: 0, syncing: false,
		programs: [], turns: 5, seen: 3, foreground: ["vim"], error: "", resumes: "",
	}];
	for (let v = OLDEST_PROTOCOL; v <= PROTOCOL_VERSION; v++) {
		fake.onlySpeaks = v;
		const first = await connectToUnix(path, 2000);
		assert first.ok;
		if (!first.ok) { return; }
		const got = await attachFrom(first.value, dialUnix(path), (): void => {}, vtBuild(), 80, 24, 5000);
		assert got.ok, `attach to a server of protocol ${v}`;
		if (!got.ok) { continue; }
		assert got.value.link.version == v;
		assert got.value.attached.layout.contexts.length == 1;
		got.value.link.detach();
	}
	fake.close();
	cleanUp(path);
}

test "a window does not step down for a refusal that is not about the protocol version" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path, ScreenFormat.Native);
	fake.refusal = "the server is stopping";
	const first = await connectToUnix(path, 2000);
	assert first.ok;
	if (!first.ok) { return; }
	const got = await attachFrom(first.value, dialUnix(path), (): void => {}, vtBuild(), 80, 24, 5000);
	assert !got.ok;
	if (!got.ok) { assert got.error.why.includes("stopping"); }
	assert fake.hellos == 1;
	fake.close();
	cleanUp(path);
}

test "the fake server sends a layout before the events of a command, as the real server does" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path, ScreenFormat.Native);
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	const kinds: string[] = [];
	link.listen((ms: Message[]): void => {
		for (const m of ms) {
			if (m.kind == MessageKind.Layout) {
				kinds.push(`layout ${m.tabs[0].root.panes().length}`);
			} else if (m.kind == MessageKind.Event && m.event.kind == EventKind.PaneOpened) {
				kinds.push("opened");
			}
		}
	}, (why: string): void => {});
	link.command({ kind: CommandKind.Split, pane: 2 as PaneId, axis: Axis.Stacked, before: false });
	assert await until((): boolean => kinds.includes("opened")), kinds.join(",");
	assert kinds.join(",") == "layout 3,opened", kinds.join(",");
	link.detach();
	fake.close();
	cleanUp(path);
}

test "a pane's busy question is answered by the server, and a link that ends answers busy" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path, ScreenFormat.Native);
	fake.busyPanes = [2 as PaneId];
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	assert !(await link.busy(1 as PaneId));
	assert await link.busy(2 as PaneId);
	link.connection.close();
	assert await until((): boolean => link.ended !== null);
	assert await link.busy(1 as PaneId);
	fake.close();
	cleanUp(path);
}

test "the round trip starts at its first sample, then moves an eighth of the way to each new one" {
	assert smoothed(null, 80) == 80;
	assert smoothed(80, 160) == 90;
	assert smoothed(90, 90) == 90;
}
