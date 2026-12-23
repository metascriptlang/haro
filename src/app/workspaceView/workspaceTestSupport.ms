import { removeAll } from "std/fs";
import { dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { dialUnix } from "../../client/connect";
import { FakeServer, startFake } from "../../client/fakeServer";
import { Dial, ServerLink, attach } from "../../client/link";
import { Config, defaults } from "../../config/config";
import { HookPane, KeyAnswer, UNHANDLED } from "../../config/hookPane";
import { KeyEvent } from "../../keys/keys";
import { ScreenFormat } from "../../server/protocol";
import { connectToUnix } from "../../server/transport";
import { TitleButtons, TitleStrip } from "../../surface/surface";
import { vtBuild } from "../../vt/snapshot";
import { CommandDone, writeText } from "../../vt/vt";
import { HostPane } from "../../workspace/hosted";
import { Axis, PaneId, panes } from "../../workspace/tree";
import { CommandKind, focusedPane } from "../../workspace/workspace";
import { ConfigChange } from "../components/features/terminal/paneModel";
import { paneOf } from "../panes";
import { Stats, empty } from "../stats";
import { attachTo, retryNow } from "./hostLink";
import { addRemote } from "./hostList";
import { connect, open } from "./lifecycle";
import { LinkedHost } from "./linkedHost";
import { quit } from "./quit";
import { WindowHost, WorkspaceView, paneAt, primary } from "./view";

const WAIT_MS: float64 = 10000;

let dirs: int32 = 0;

export function freshPath(): string {
	dirs += 1;
	return join(join(tmpDir(), `haro-view-${Date.now()}-${dirs}`), "s.sock");
}

export function cleanUp(path: string): void {
	const _removed = removeAll(dirname(path));
}

export async function until(done: () => boolean): Promise<boolean> {
	const start = performance.now();
	while (!done()) {
		if (performance.now() - start > WAIT_MS) { return false; }
		await sleepAsync(2);
	}
	return true;
}

export async function linked(path: string): Promise<ServerLink> {
	const got = await connectToUnix(path, 2000);
	if (!got.ok) { throw new Error(`no connection to ${path}`); }
	const link = new ServerLink(got.value);
	link.begin();
	return link;
}

export function fakeWithTwoPanes(path: string): FakeServer {
	const fake = startFake(path, ScreenFormat.Native);
	if (!fake.ok) {
		throw new Error(`the fake server did not listen: ${fake.error.toString()}`);
	}
	const f = fake.value;
	const _tab = f.apply({ kind: CommandKind.NewTab });
	const _split = f.apply({
		kind: CommandKind.Split,
		pane: 1 as PaneId,
		axis: Axis.SideBySide,
		before: false,
	});
	f.paneOf(1 as PaneId)?.vt.writeText("one-marker\r\n");
	f.paneOf(2 as PaneId)?.vt.writeText("two-marker\r\n");
	return f;
}

export class Notes {
	lines: string[] = [];
	fatal: string = "";
	woke: () => void = (): void => {};
	wakes: int32 = 0;
	due: (() => void)[] = [];
	book: string = "";
	opened: int32 = 0;
	reloaded: int32 = 0;
	quits: int32 = 0;
	badges: int32[] = [];
	configured: (change: ConfigChange) => void = (
		change: ConfigChange,
	): void => {};
	drags: int32 = 0;
	zooms: int32 = 0;
	minimized: int32 = 0;
	maximized: int32 = 0;
	maximizeAt: string = "";
	strip: TitleStrip = {
		height: 0,
		leading: 0,
		buttons: TitleButtons.None,
	};
	viewCommands: string[] = [];
	notified: string[] = [];
	rung: string[] = [];
	viewRefusal: string = "";
}

export function testHost(notes: Notes): WindowHost {
	return {
		titleBar: (): TitleStrip => notes.strip,
		startWindowDrag: (): void => {
			notes.drags += 1;
		},
		titleBarDoubleClick: (): void => {
			notes.zooms += 1;
		},
		minimizeWindow: (): void => {
			notes.minimized += 1;
		},
		toggleMaximizeWindow: (): void => {
			notes.maximized += 1;
		},
		placeMaximizeButton: (
			x: float64,
			y: float64,
			width: float64,
			height: float64,
		): void => {
			notes.maximizeAt = `${x},${y} ${width}x${height}`;
		},
		setTitle: (title: string, belled: boolean): void => {},
		notify: (title: string, body: string, silent: boolean): void => {
			notes.notified.push(`${title}|${body}|${silent}`);
		},
		openLink: (uri: string): void => {},
		attention: (): void => {},
		ring: (file: string | null): void => {
			notes.rung.push(file ?? "Haro's own");
		},
		setBadge: (count: int32): void => {
			notes.badges.push(count);
		},
		setHand: (on: boolean): void => {},
		openConfig: (): void => {
			notes.opened += 1;
		},
		reloadConfig: (): void => {
			notes.reloaded += 1;
		},
		viewCommand: (view: string, command: string): Result<void, string> => {
			if (notes.viewRefusal != "") { return Result.err(notes.viewRefusal); }
			notes.viewCommands.push(`${view}.${command}`);
			return Result.ok(null);
		},
		quit: (): void => {
			notes.quits += 1;
		},
		wake: (): void => {
			notes.wakes += 1;
			notes.woke();
		},
		report: {
			note: (message: string): void => {
				notes.lines.push(message);
			},
			fail: (message: string): void => {
				notes.fatal = message;
			},
		},
		timing: {
			clock: (): float64 => performance.now(),
			schedule: (run: () => void): void => {
				notes.due.push(run);
			},
		},
		keyHook: {
			answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> =>
				Result.ok(UNHANDLED),
		},
		shellHook: {
			prompted: (pane: HookPane, at: int32): Result<void, string> =>
				Result.ok(null),
			commandDone: (pane: HookPane, done: CommandDone): Result<void, string> =>
				Result.ok(null),
		},
		events: {
			onWake: (handler: () => void): void => {
				notes.woke = handler;
			},
			onMenu: (handler: (id: string) => void): void => {},
			onCloseRequest: (handler: () => void): void => {},
			onConfig: (handler: (change: ConfigChange) => void): void => {
				notes.configured = handler;
			},
		},
		stats: Stats.empty(),
		fontFamily: "",
		hostBook: {
			path: notes.book,
			dial: (address: string): Dial => dialUnix(address),
		},
		viewStore: "",
	};
}

export function openView(notes: Notes): WorkspaceView {
	const host = testHost(notes);
	return WorkspaceView.open({ host, config: defaults() });
}

export async function dialledView(
	host: WindowHost,
	path: string,
	config: Config = defaults(),
): Promise<WorkspaceView> {
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	if (!got.ok) { throw new Error(`attach: ${got.error.why}`); }
	return WorkspaceView.open({ host, config, link, attached: got.value });
}

export async function attachedView(
	notes: Notes,
	path: string,
	config: Config = defaults(),
): Promise<WorkspaceView> {
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	if (!got.ok) { throw new Error(`attach: ${got.error.why}`); }
	const host = testHost(notes);
	const v = WorkspaceView.open({ host, config, link, attached: got.value });
	v.connect();
	await v.attachTo(link, got.value);
	return v;
}

export async function screenAt(
	v: WorkspaceView,
	at: HostPane,
): Promise<string> {
	const pane = v.paneAt(at);
	if (pane === null) { return "<no pane>"; }
	const _frame = await pane.shell.frame();
	const shot = await pane.shell.snapshot();
	return shot === null ? "<no screen>" : shot.bytes.asString();
}

export async function showsAt(
	v: WorkspaceView,
	at: HostPane,
	wanted: string,
): Promise<boolean> {
	const start = performance.now();
	while (performance.now() - start < WAIT_MS) {
		if ((await screenAt(v, at)).includes(wanted)) { return true; }
		await sleepAsync(5);
	}
	return false;
}

export async function screenOf(v: WorkspaceView, id: int32): Promise<string> {
	const pane = v.primary().panes.paneOf(id as PaneId);
	if (pane === null) { return "<no pane>"; }
	const shot = await pane.shell.snapshot();
	if (shot === null) { return "<no screen>"; }
	return shot.bytes.asString();
}

export async function shows(
	v: WorkspaceView,
	id: int32,
	wanted: string,
): Promise<boolean> {
	const start = performance.now();
	while (performance.now() - start < WAIT_MS) {
		if ((await screenOf(v, id)).includes(wanted)) { return true; }
		await sleepAsync(5);
	}
	return false;
}

export function treeIds(v: WorkspaceView): string {
	const ids: string[] = [];
	for (const tab of v.primary().w.tabs) {
		for (const p of tab.root.panes()) { ids.push(`${p.id as int32}`); }
	}
	return ids.join(",");
}

export function runningIds(v: WorkspaceView): string {
	return v
		.primary()
		.panes.running.map((r): string => `${r.id as int32}`)
		.join(",");
}

export function focusedIs(v: WorkspaceView, id: int32): boolean {
	const f = v.primary().w.focusedPane();
	return f !== null && f == (id as PaneId);
}

export function at(h: LinkedHost, pane: int32): HostPane {
	return { host: h.id, pane: pane as PaneId };
}

export function seqOf(fake: FakeServer, pane: int32): uint64 {
	return fake.paneOf(pane as PaneId)?.seq ?? (99 as uint64);
}

export async function noted(notes: Notes, text: string): Promise<boolean> {
	const start = performance.now();
	while (performance.now() - start < WAIT_MS) {
		if (notes.lines.some((l: string): boolean => l.includes(text))) {
			return true;
		}
		const due = notes.due;
		notes.due = [];
		for (const run of due) { run(); }
		await sleepAsync(10);
	}
	return false;
}

export async function settled(notes: Notes): Promise<boolean> {
	for (let i: int32 = 0; i < 50; i++) {
		const due = notes.due;
		notes.due = [];
		for (const run of due) { run(); }
		await sleepAsync(20);
		if (notes.due.length == 0) { return true; }
	}
	return false;
}

export interface TwoHosts {
	v: WorkspaceView;
	notes: Notes;
	local: FakeServer;
	remote: FakeServer;
	paths: string[];
	build: LinkedHost;
}

export async function twoHosts(): Promise<TwoHosts> {
	const localPath = freshPath();
	const remotePath = freshPath();
	const local = fakeWithTwoPanes(localPath);
	const remote = fakeWithTwoPanes(remotePath);
	remote.paneOf(1 as PaneId)?.vt.writeText("remote-marker\r\n");
	const notes = new Notes();
	const v = await attachedView(notes, localPath);
	const build = v.addRemote("build", dialUnix(remotePath));
	v.retryNow(build);
	return { v, notes, local, remote, paths: [localPath, remotePath], build };
}

export async function closeAll(t: TwoHosts): Promise<void> {
	await t.v.quit();
	t.local.close();
	t.remote.close();
	for (const p of t.paths) { cleanUp(p); }
}
