import { PixelRatio } from "../../../neon/src/api/pixelRatio";
import { realpath, removeAll, writeFile } from "std/fs";
import { HaroLayout, tweakedLayout } from "../surface/viewLayout";
import { join } from "std/fs/path";
import { homeDir, tmpDir } from "std/os";
import { cwd } from "std/process";
import { flush } from "../../../neon/src/core/runtime";
import { createEffect } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { NeonEvent, neonEvent } from "../../../neon/src/render/event";
import {
	ViewHandle, MeasureRect, MeasureError,
} from "../../../neon/src/components/primitives";
import { HostNode, mockHost, mockNode, render } from "../../../neon/src/render/host";
import { DevNode } from "../../../neon/src/devtools/driver";
import { WindowArea, windowHost, windowNode } from "../../../neon/src/platform/void/windowHost";
import { FontId } from "../../../void/src/void2d/font";
import { familyFont } from "../../../neon/src/platform/void/host";
import { CloseReason, Connection, connectToUnix, listenUnix } from "../server/transport";
import { MAX_SCREEN_BYTES, Message, MessageKind, OLDEST_PROTOCOL, ScreenFormat, encode } from "../server/protocol";
import { append } from "../pty/bytes";
import { Server, start, stop } from "../server/serve";
import { Config, defaults, parse } from "../config/config";
import { HookPane, KeyAnswer, UNHANDLED } from "../config/hooks";
import { KeyEvent } from "../keys/keys";
import { CommandDone, writeText } from "../vt/vt";
import { Action, KeyEntry } from "../input/bindings";
import { AppCommandKind } from "../command/command";
import { Step, Unit } from "../select/select";
import { HostAsk } from "./components/features/hosts/hostDialogModel";
import { Closing, ask } from "./components/features/confirm/confirmModel";
import { vtBuild } from "../vt/snapshot";
import { Axis, Pane, PaneId, Placed, TabId, panes } from "../workspace/tree";
import { HostId, HostPane } from "../workspace/hosted";
import { PaneScroll, SidebarAgent, SidebarHost, SidebarTab } from "../surface/sidebar";
import { ProgramNeed, ProgramState } from "../vt/programStatus";
import { TitleStrip } from "../surface/surface";
import { CommandKind, activeSession, focusedPane, sessionWith } from "../workspace/workspace";
import { Dial, DialError, Failure, ServerLink, attach, attachFrom } from "../client/link";
import { readKept } from "../client/hostBook";
import { FakeServer, startFake } from "../client/fakeServer";
import { dialUnix } from "../client/connect";
import { Stats, empty } from "./stats";
import { registerChromeFont } from "./components/ui/chromeText";
import { CHROME_FONT_FAMILY } from "./theme";
import { App } from "./app";
import { UserViews, close, reload } from "./userViews";
import { ConfigChange, ConfigOutcome } from "./components/features/terminal/paneModel";
import { PaneContext, empty } from "../workspace/paneContext";
import { RunningPane, paneOf } from "./panes";
import { keyed } from "./components/features/terminal/paneEvents";
import {
	WindowHost,
	WorkspaceView,
	attachTo,
	connect,
	detachPanes,
	LinkState,
	LinkedHost,
	addHost,
	addHosts,
	addRemote,
	askHost,
	laidOut,
	redraw,
	newTabOn,
	open,
	paneAt,
	primary,
	quit,
	run,
	removeHost,
	retryNow,
	selectTab,
	send,
	shownHost,
	sidebarHosts,
	surface,
	windowAction,
	swapPane,
	dismissPaneMenu,
	openChecked,
} from "./workspaceView";

const WAIT_MS: float64 = 10000;

let dirs: int32 = 0;

function chromeWindowFont(): FontId {
	const font = familyFont(CHROME_FONT_FAMILY, 400, false);
	if (!font.ok) { throw new Error(`chrome window font: ${font.error.toString()}`); }
	return font.value;
}

function freshPath(): string {
	dirs += 1;
	return join(join(tmpDir(), `haro-view-${Date.now()}-${dirs}`), "s.sock");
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

function fakeWithTwoPanes(path: string): FakeServer {
	const fake = startFake(path, ScreenFormat.Native);
	if (!fake.ok) { throw new Error(`the fake server did not listen: ${fake.error.toString()}`); }
	const f = fake.value;
	const _tab = f.apply({ kind: CommandKind.NewTab });
	const _split = f.apply({ kind: CommandKind.Split, pane: 1 as PaneId, axis: Axis.SideBySide, before: false });
	f.paneOf(1 as PaneId)?.vt.writeText("one-marker\r\n");
	f.paneOf(2 as PaneId)?.vt.writeText("two-marker\r\n");
	return f;
}

class Notes {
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
	configured: (change: ConfigChange) => void = (change: ConfigChange): void => {};
	drags: int32 = 0;
	zooms: int32 = 0;
	strip: TitleStrip = { height: 0, leading: 0 };
	viewCommands: string[] = [];
	viewRefusal: string = "";
}

function hostOf(notes: Notes): WindowHost {
	return {
		titleBar: (): TitleStrip => notes.strip,
		startWindowDrag: (): void => { notes.drags += 1; },
		titleBarDoubleClick: (): void => { notes.zooms += 1; },
		setTitle: (title: string, belled: boolean): void => {},
		notify: (title: string, body: string): void => {},
		openLink: (uri: string): void => {},
		attention: (): void => {},
		setBadge: (count: int32): void => { notes.badges.push(count); },
		setHand: (on: boolean): void => {},
		openConfig: (): void => { notes.opened += 1; },
		reloadConfig: (): void => { notes.reloaded += 1; },
		viewCommand: (view: string, command: string): Result<void, string> => {
			if (notes.viewRefusal != "") { return Result.err(notes.viewRefusal); }
			notes.viewCommands.push(`${view}.${command}`);
			return Result.ok(null);
		},
		quit: (): void => { notes.quits += 1; },
		wake: (): void => {
			notes.wakes += 1;
			notes.woke();
		},
		report: {
			note: (message: string): void => { notes.lines.push(message); },
			fail: (message: string): void => { notes.fatal = message; },
		},
		timing: {
			clock: (): float64 => performance.now(),
			schedule: (run: () => void): void => { notes.due.push(run); },
		},
		keyHook: {
			answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> => Result.ok(UNHANDLED),
		},
		shellHook: {
			prompted: (pane: HookPane, at: int32): Result<void, string> => Result.ok(null),
			commandDone: (pane: HookPane, done: CommandDone): Result<void, string> => Result.ok(null),
		},
		events: {
			onWake: (handler: () => void): void => { notes.woke = handler; },
			onMenu: (handler: (id: string) => void): void => {},
			onCloseRequest: (handler: () => void): void => {},
			onConfig: (handler: (change: ConfigChange) => void): void => { notes.configured = handler; },
		},
		stats: Stats.empty(),
		fontFamily: "",
		hostBook: { path: notes.book, dial: (address: string): Dial => dialUnix(address) },
		viewStore: "",
	};
}

async function screenOf(v: WorkspaceView, id: int32): Promise<string> {
	const pane = v.primary().panes.paneOf(id as PaneId);
	if (pane === null) { return "<no pane>"; }
	const shot = await pane.shell.snapshot();
	if (shot === null) { return "<no screen>"; }
	return shot.bytes.asString();
}

async function shows(v: WorkspaceView, id: int32, wanted: string): Promise<boolean> {
	const start = performance.now();
	while (performance.now() - start < WAIT_MS) {
		if ((await screenOf(v, id)).includes(wanted)) { return true; }
		await sleepAsync(5);
	}
	return false;
}

function treeIds(v: WorkspaceView): string {
	const ids: string[] = [];
	for (const tab of v.primary().w.tabs) {
		for (const p of tab.root.panes()) { ids.push(`${p.id as int32}`); }
	}
	return ids.join(",");
}

function runningIds(v: WorkspaceView): string {
	return v.primary().panes.running.map((r): string => `${r.id as int32}`).join(",");
}

function focusedIs(v: WorkspaceView, id: int32): boolean {
	const f = v.primary().w.focusedPane();
	return f !== null && f == (id as PaneId);
}

test "window close and config commands share the public dispatcher and keep close confirmation" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	const h = v.surface();
	h.run({ kind: AppCommandKind.OpenConfig });
	v.windowAction(Action.ReloadConfig);
	assert notes.opened == 1 && notes.reloaded == 1;
	v.confirm.ask({ what: Closing.Window, program: "vim", count: 1 }, 8, 800);
	flush();
	h.run({ kind: AppCommandKind.CloseWindow });
	assert notes.quits == 0 && v.confirm.visible();
	h.run({ kind: AppCommandKind.CancelClose });
	flush();
	assert !v.confirm.visible();
	h.run({ kind: AppCommandKind.CloseWindow });
	assert await until((): boolean => notes.quits == 1);
	assert notes.lines.includes("Close Window, Quit or a keybind asked to close");
}

test "layout commands change the shown layout, keep the change in the view store, and name a missing node" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	const root: HaroLayout = { kind: "row", children: [
		{ kind: "block", id: "side", view: "sessions", px: 268 },
		{ kind: "stack", id: "panel", hidden: true, active: "files", children: [
			{ kind: "block", id: "files", view: "agents" },
			{ kind: "block", id: "inbox", view: "status" },
		] },
	] };
	v.layoutRoot = (): HaroLayout | null => root;
	const h = v.surface();
	h.run({ kind: AppCommandKind.ToggleLayoutNode, id: "panel" });
	h.run({ kind: AppCommandKind.SelectLayoutChild, stack: "panel", child: "inbox" });
	h.run({ kind: AppCommandKind.ResizeLayoutNode, id: "side", px: null, weight: 2 });
	const shown = tweakedLayout(root, v.layoutTweaks());
	const panel = shown.children![1];
	assert panel.hidden == false && panel.active == "inbox", JSON.stringify(panel);
	assert shown.children![0].weight == 2 && shown.children![0].px === null;
	assert (v.store.get("layout.tweaks") ?? "").includes("inbox");
	h.run({ kind: AppCommandKind.ShowLayoutNode, id: "panel", shown: false });
	assert tweakedLayout(root, v.layoutTweaks()).children![1].hidden == true;
	h.run({ kind: AppCommandKind.ToggleLayoutNode, id: "nowhere" });
	assert notes.lines.some((line: string): boolean => line.includes("layout.toggle") && line.includes("'nowhere'")),
		notes.lines.join("\n");
}

test "on an older server a split left is refused with a notice, and a split right still opens a pane" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	fake.onlySpeaks = OLDEST_PROTOCOL;
	const notes = new Notes();
	const first = await connectToUnix(path, 2000);
	assert first.ok;
	if (!first.ok) { return; }
	const got = await attachFrom(first.value, dialUnix(path), (): void => {}, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const link = got.value.link;
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value.attached);
	v.connect();
	await v.attachTo(link, got.value.attached);
	assert runningIds(v) == "1,2";
	v.windowAction(Action.SplitLeft);
	const said = v.focusedModel()?.notice.text ?? "";
	assert said.startsWith("No split left or up") && said.includes(`protocol ${OLDEST_PROTOCOL}`), said;
	v.windowAction(Action.SplitRight);
	assert await until((): boolean => runningIds(v) == "1,2,3");
	assert fake.w.tabs[0].root.panes().length == 3;
	assert notes.fatal == "" && link.ended === null;
	link.detach();
	fake.close();
	cleanUp(path);
}

test "a split or zoom that names a pane acts on that pane, not the focused one" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const first = await connectToUnix(path, 2000);
	assert first.ok;
	if (!first.ok) { return; }
	const got = await attachFrom(first.value, dialUnix(path), (): void => {}, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const link = got.value.link;
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value.attached);
	v.connect();
	await v.attachTo(link, got.value.attached);
	assert await until((): boolean => focusedIs(v, 2));
	const one: HostPane = { host: v.primary().id, pane: 1 as PaneId };
	const order = (): string => fake.w.tabs[0].root.panes()
		.map((p: Pane): string => `${p.id as int32}`).join(",");
	v.run({ kind: AppCommandKind.SplitPane, pane: one, axis: Axis.SideBySide, before: false });
	assert await until((): boolean => order() == "1,3,2"), order();
	v.run({ kind: AppCommandKind.ZoomPane, pane: one });
	assert await until((): boolean => {
		const zoomed = fake.w.tabs[0].zoomed;
		return zoomed !== null && zoomed == (1 as PaneId);
	});
	assert await until((): boolean => v.tabs()[0].tabs[0].zoomed);
	assert notes.fatal == "" && link.ended === null;
	link.detach();
	fake.close();
	cleanUp(path);
}

test "a window over a real socket shows the server's panes, sends typing as input, and follows the server's events" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	assert runningIds(v) == "1,2";
	assert treeIds(v) == "1,2";
	assert await shows(v, 1, "one-marker");
	assert await shows(v, 2, "two-marker");

	v.primary().panes.paneOf(1 as PaneId)?.model.io.text("typed-in\r", 0);
	assert await shows(v, 1, "typed-in");
	assert fake.paneOf(1 as PaneId)?.seq == 1;

	v.send({ kind: CommandKind.Split, pane: 2 as PaneId, axis: Axis.Stacked, before: false });
	assert await until((): boolean => runningIds(v) == "1,2,3" && treeIds(v) == "1,2,3" && focusedIs(v, 3));
	v.send({ kind: CommandKind.ClosePane, pane: 1 as PaneId });
	assert await until((): boolean => runningIds(v) == "2,3" && treeIds(v) == "2,3");
	assert notes.fatal == "";

	await v.detachPanes();
	assert await until((): boolean => fake.byes == 1);
	assert v.primary().panes.running.length == 0;
	assert fake.panes.length == 2;

	const again = await linked(path);
	const reattached = await attach(again, vtBuild(), 80, 24, 5000);
	assert reattached.ok;
	if (reattached.ok) {
		await v.attachTo(again, reattached.value);
		assert runningIds(v) == "2,3";
		assert await shows(v, 2, "two-marker");
	}
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "closing the lower of two stacked server panes grows the upper pane's terminal to the tab's height" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	v.send({ kind: CommandKind.Split, pane: 2 as PaneId, axis: Axis.Stacked, before: false });
	assert await until((): boolean => runningIds(v) == "1,2,3" && treeIds(v) == "1,2,3");
	v.send({ kind: CommandKind.ClosePane, pane: 3 as PaneId });
	assert await until((): boolean => runningIds(v) == "1,2" && treeIds(v) == "1,2");
	const upper = v.layout().panes.find((p: Placed): boolean => p.pane.id == (2 as PaneId));
	assert upper !== undefined && upper.rect.rows == v.layout().rows, `${upper?.rect.rows} of ${v.layout().rows}`;
	const model = v.primary().panes.paneOf(2 as PaneId)?.model ?? null;
	assert await until((): boolean => model !== null && upper !== undefined && model.rows == upper.rect.rows),
		`grid ${model?.rows} rows, rect ${upper?.rect.rows}`;
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a window shows the server's pane exit and start failure the way an in-process shell does, and the server closes the pane" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	fake.endPane(1 as PaneId, { kind: MessageKind.Exited, pane: 1 as PaneId, code: 3 });
	assert await until((): boolean => runningIds(v) == "2" && treeIds(v) == "2"), runningIds(v);
	assert notes.lines.includes("pane 1: the shell exited with code 3"), notes.lines.join("\n");
	fake.endPane(2 as PaneId, { kind: MessageKind.Failed, pane: 2 as PaneId, reason: "no such shell" });
	assert await until((): boolean => notes.lines.includes("the last pane closed")), notes.lines.join("\n");
	assert notes.lines.includes("pane 2: no such shell"), notes.lines.join("\n");
	assert notes.fatal == "";
	fake.close();
	cleanUp(path);
}

function chunkOf(messages: Message[]): uint8[] {
	const chunk: uint8[] = [];
	for (const m of messages) {
		const bytes = encode(m);
		if (!bytes.ok) { throw new Error(`encode: ${bytes.error.toString()}`); }
		chunk.append(bytes.value);
	}
	return chunk;
}

function outputs(pane: int32, from: uint64, count: int32, word: string): Message[] {
	const out: Message[] = [];
	for (let i: int32 = 0; i < count; i++) {
		const text = `${word}-${i}\r\n`;
		out.push({ kind: MessageKind.Output, pane: pane as PaneId, seq: from + (i as uint64), bytes: [...text.asBytes()] });
	}
	return out;
}

async function noted(notes: Notes, text: string): Promise<boolean> {
	const start = performance.now();
	while (performance.now() - start < WAIT_MS) {
		if (notes.lines.some((l: string): boolean => l.includes(text))) { return true; }
		const due = notes.due;
		notes.due = [];
		for (const run of due) { run(); }
		await sleepAsync(10);
	}
	return false;
}

async function settled(notes: Notes): Promise<boolean> {
	for (let i: int32 = 0; i < 50; i++) {
		const due = notes.due;
		notes.due = [];
		for (const run of due) { run(); }
		await sleepAsync(20);
		if (notes.due.length == 0) { return true; }
	}
	return false;
}

test "many outputs that arrive together wake only their pane, as one feed and one frame request" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	assert await shows(v, 1, "one-marker");
	assert await settled(notes);
	const wakes = notes.wakes;
	link.received(chunkOf(outputs(1, 1, 50, "burst")));
	assert notes.wakes == wakes, `${notes.wakes - wakes} window-wide wakes`;
	assert notes.due.length == 1, `${notes.due.length} frame requests`;
	assert await shows(v, 1, "burst-49");
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "typing in quick succession reaches the server in the order it was typed" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	const io = v.primary().panes.paneOf(1 as PaneId)?.model.io ?? null;
	assert io !== null;
	if (io === null) { return; }
	let wanted = "";
	for (let i: int32 = 0; i < 30; i++) {
		io.text(`${i}.`, 0);
		wanted += `${i}.`;
	}
	assert await until((): boolean => seqOf(fake, 1) == 30), `${seqOf(fake, 1)} inputs`;
	assert await shows(v, 1, wanted), await screenOf(v, 1);
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "typing after the server pauses waits in the window, and reaches the next server in order once the window attaches to it" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	const typeInto = (text: string): void => { v.primary().panes.paneOf(1 as PaneId)?.model.io.text(text, 0); };
	typeInto("a.");
	assert await until((): boolean => seqOf(fake, 1) == 1), `${seqOf(fake, 1)} inputs`;
	const first = fake.latest;
	assert first !== null;
	if (first === null) { return; }
	fake.send(first, { kind: MessageKind.Pause });
	assert await until((): boolean => fake.pausedAnswers == 1), "the window did not answer the pause";
	typeInto("b.");
	typeInto("c.");
	await sleepAsync(50);
	assert seqOf(fake, 1) == 1, "typing after the pause reached the pausing server";
	first.close();
	assert await until((): boolean => v.primary().link === null), "the window did not see its server go";
	const next = await linked(path);
	const again = await attach(next, vtBuild(), 80, 24, 5000);
	assert again.ok;
	if (!again.ok) { return; }
	await v.attachTo(next, again.value);
	assert await until((): boolean => seqOf(fake, 1) == 3), `${seqOf(fake, 1)} inputs after the reattach`;
	assert await shows(v, 1, "a.b.c."), await screenOf(v, 1);
	typeInto("d.");
	assert await until((): boolean => seqOf(fake, 1) == 4), "typing after the reattach is held";
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

function paneNavigationConfig(): Config {
	const config = parse(`{"keybinds":[{"keys":"ctrl+h","action":"focus_pane_left"},{"keys":"ctrl+l","action":"focus_pane_right"},{"keys":"ctrl+j","action":"focus_pane_down"}]}`);
	if (!config.ok) { throw new Error(config.error); }
	return config.value;
}

function ctrlKey(code: string): NeonEvent {
	const e = neonEvent("keydown");
	e.code = code;
	e.mods = 2;
	return e;
}

test "ctrl h and l move between side-by-side panes and wrap at the window's edge, and ctrl j with no pane below reaches the program" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), paneNavigationConfig(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	assert await until((): boolean => focusedIs(v, 2));
	const two = v.primary().panes.paneOf(2 as PaneId)?.model ?? null;
	assert two !== null;
	if (two === null) { return; }
	two.keyed(ctrlKey("KeyL"));
	assert await settled(notes);
	assert await until((): boolean => focusedIs(v, 1)), "ctrl l at the right edge did not wrap to the left pane";
	assert seqOf(fake, 2) == 0;
	const one = v.primary().panes.paneOf(1 as PaneId)?.model ?? null;
	assert one !== null;
	if (one === null) { return; }
	one.keyed(ctrlKey("KeyH"));
	assert await settled(notes);
	assert await until((): boolean => focusedIs(v, 2)), "ctrl h at the left edge did not wrap to the right pane";
	assert seqOf(fake, 1) == 0;
	two.keyed(ctrlKey("KeyJ"));
	assert await until((): boolean => seqOf(fake, 2) == 1), `${seqOf(fake, 2)} inputs`;
	assert focusedIs(v, 2);
	two.keyed(ctrlKey("KeyH"));
	assert await settled(notes);
	assert await until((): boolean => focusedIs(v, 1));
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a view reads each pane's scroll and the selection a pane action makes in the focused pane" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	const scrollOf = (): PaneScroll | null => v.sidebarHosts()[0].tabs[0].panes[0].scroll;
	assert await until((): boolean => scrollOf() !== null);
	const scroll = scrollOf();
	assert scroll !== null && scroll.fromBottom == 0 && scroll.len > 0 && scroll.total >= scroll.len;
	assert v.sidebarHosts()[0].tabs[0].panes[0].selection === null;
	v.run({ kind: AppCommandKind.PaneAction, pane: null, action: Action.SelectAll });
	const selectedIn = (): int32 => v.sidebarHosts()[0].tabs[0].panes.filter((p): boolean => p.selection !== null).length as int32;
	assert await until((): boolean => selectedIn() == 1), `${selectedIn()} panes selected`;
	v.run({ kind: AppCommandKind.PaneAction, pane: { host: 0 as HostId, pane: 99 as PaneId }, action: Action.SelectAll });
	assert notes.lines.some((l): boolean => l.includes("SelectAll: no pane 99")), notes.lines.join("|");
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "send_text types into the named pane and swap_panes exchanges two panes' places" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	const order = (): string => v.sidebarHosts()[0].tabs[0].panes.map((p): string => `${p.id}`).join(",");
	assert order() == "1,2", order();
	const before = seqOf(fake, 2);
	v.run({ kind: AppCommandKind.SendText, pane: { host: 0 as HostId, pane: 2 as PaneId }, text: "echo hi\n" });
	assert await until((): boolean => seqOf(fake, 2) > before), `${seqOf(fake, 2)} inputs`;
	assert seqOf(fake, 1) == 0;
	v.run({ kind: AppCommandKind.SendText, pane: { host: 0 as HostId, pane: 99 as PaneId }, text: "x" });
	assert notes.lines.some((l): boolean => l.includes("send_text: no pane 99")), notes.lines.join("|");
	v.run({ kind: AppCommandKind.SwapPanes, pane: { host: 0 as HostId, pane: 1 as PaneId }, target: 2 as PaneId });
	assert await until((): boolean => order() == "2,1"), order();
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a view selects at a cell, reads the anchor first and the moving end last after an adjust, and clears" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	const shown = (i: int32): string => {
		const s = v.sidebarHosts()[0].tabs[0].panes[i].selection;
		return s === null ? "none" : `${s.start.row}:${s.start.col}>${s.end.row}:${s.end.col}`;
	};
	const one = { host: 0 as HostId, pane: 1 as PaneId };
	v.run({ kind: AppCommandKind.SelectAt, pane: one, row: 0, col: 4, unit: Unit.Cell });
	assert await until((): boolean => shown(0) == "0:4>0:4"), shown(0);
	assert shown(1) == "none";
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Right });
	assert await until((): boolean => shown(0) == "0:4>0:5"), shown(0);
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Left });
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Left });
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Left });
	assert await until((): boolean => shown(0) == "0:4>0:2"), shown(0);
	v.run({ kind: AppCommandKind.SelectAt, pane: one, row: 0, col: 1, unit: Unit.Word });
	assert await until((): boolean => shown(0) == "0:0>0:9"), shown(0);
	v.run({ kind: AppCommandKind.ClearSelection, pane: one });
	assert await until((): boolean => shown(0) == "none"), shown(0);
	v.run({ kind: AppCommandKind.AdjustSelection, pane: { host: 0 as HostId, pane: 2 as PaneId }, step: Step.Up });
	assert await until((): boolean => notes.lines.some((l): boolean => l.includes("pane 2: no selection to adjust"))), notes.lines.join("|");
	v.run({ kind: AppCommandKind.AdjustSelection, pane: { host: 0 as HostId, pane: 99 as PaneId }, step: Step.Up });
	assert notes.lines.some((l): boolean => l.includes("adjust_selection: no pane 99")), notes.lines.join("|");
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "ctrl h reaches Neovim in a pane that runs it, and moves the focus again once it quits" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	fake.contexts = [{ ...PaneContext.empty(2 as PaneId), foreground: ["/opt/homebrew/bin/nvim", "notes.md"] }];
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), paneNavigationConfig(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	assert await until((): boolean => focusedIs(v, 2));
	const programs = v.sidebarHosts()[0].tabs[0].panes.map((p): string => `${p.id}:${p.program}`).join(",");
	assert programs == "1:,2:nvim", programs;
	const argv = v.sidebarHosts()[0].tabs[0].panes.map((p): string => `${p.id}:${p.argv.join(" ")}`).join(",");
	assert argv == "1:,2:/opt/homebrew/bin/nvim notes.md", argv;
	const two = v.primary().panes.paneOf(2 as PaneId)?.model ?? null;
	assert two !== null;
	if (two === null) { return; }
	two.keyed(ctrlKey("KeyH"));
	assert await settled(notes);
	assert await until((): boolean => seqOf(fake, 2) == 1), `${seqOf(fake, 2)} inputs`;
	assert focusedIs(v, 2);
	fake.contexts = [];
	const c = fake.latest;
	assert c !== null;
	if (c === null) { return; }
	fake.layoutTo(c, []);
	assert await until((): boolean => v.primary().contexts.length == 0);
	two.keyed(ctrlKey("KeyH"));
	assert await settled(notes);
	assert await until((): boolean => focusedIs(v, 1));
	assert seqOf(fake, 2) == 1;
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a screen in the middle of a pane's output replaces its terminal, answers no query, and later output follows it" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	assert await shows(v, 1, "one-marker");
	const jump = "\x1b[2J\x1b[Hjumped-marker\r\n\x1b[c\x1b[6n";
	const messages = outputs(1, 1, 1, "before");
	messages.push({
		kind: MessageKind.Screen,
		pane: 1 as PaneId,
		cols: 80,
		rows: 24,
		format: ScreenFormat.VtBytes,
		bytes: [...jump.asBytes()],
	});
	for (const m of outputs(1, 7, 2, "after")) { messages.push(m); }
	link.received(chunkOf(messages));
	assert await shows(v, 1, "after-1"), await screenOf(v, 1);
	const shown = await screenOf(v, 1);
	assert shown.includes("jumped-marker") && shown.includes("after-0"), shown;
	assert !shown.includes("one-marker") && !shown.includes("before-0"), shown;
	link.received(chunkOf(outputs(1, 8, 1, "stale")));
	assert await noted(notes, "OutOfOrder"), notes.lines.join("\n");
	await sleepAsync(100);
	assert seqOf(fake, 1) == 0, `the replay answered ${seqOf(fake, 1)} times`;
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a pane menu keeps keyboard focus on redraw and swaps live panes by identity" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(new Notes()), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	try {
		const at: HostPane = { host: v.primary().id, pane: 1 as PaneId };
		const model = v.focusedModel()!;
		let takes = 0;
		const grid = mockHost();
		grid.focus = (n: HostNode, focused: boolean): void => { if (focused) { takes++; } };
		model.grid = new ViewHandle(grid, mockNode("view") as unknown as HostNode, (): boolean => true);
		v.setPaneMenu({ at: at, active: 2 as PaneId, x: 50, y: 80 }); flush();
		v.redraw();
		assert takes == 0 && v.paneMenu() !== null;
		v.dismissPaneMenu();
		assert takes > 0;
		v.swapPane(at, 2 as PaneId);
		assert await until((): boolean => treeIds(v) == "2,1");
		assert takes > 0 && focusedIs(v, 2) && runningIds(v) == "1,2";
		assert await shows(v, 1, "one-marker") && await shows(v, 2, "two-marker");
	} finally { await v.detachPanes(); fake.close(); cleanUp(path); }
}

function viewText(node: DevNode, text: string): DevNode | null {
	if (node.tag === "text" && node.text === text) { return node; }
	for (const child of node.children) {
		const found = viewText(child, text);
		if (found !== null) { return found; }
	}
	return null;
}

test "window and guest notifications use the toast override without taking terminal keys" {
	registerChromeFont();
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const host = hostOf(new Notes());
	host.fontFamily = CHROME_FONT_FAMILY;
	const stock: string[] = [];
	host.notify = (title: string, body: string): void => { stock.push(`${title}: ${body}`); };
	const v = WorkspaceView.open(host, defaults(), "", null, null, null, link, got.value);
	const file = join(path.slice(0, path.lastIndexOf("/")), "views.ms");
	const views = new UserViews({
		file, api: `${cwd()}/assets/haro`, neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	});
	let area: WindowArea | null = null;
	let dispose: () => void = (): void => {};
	try {
		assert writeFile(file, `import { HaroViews, NeonNode, NeonEvent, Text, Pressable, ViewProps, ToastProps, notify, dismissToast } from "haro/views";
function Toast(props: ViewProps): NeonNode {
	const decoded = JSON.parse<ToastProps>(props.input ?? "{}");
	if (!decoded.ok) { throw new Error(decoded.error); }
	const toast = decoded.value;
	return <Pressable style={{height: 32}} onPress={(e: NeonEvent): void => {
		dismissToast(toast.id);
		if (toast.title === "Window") { notify("Guest", "message"); }
	}}><Text>{toast.title + ": " + toast.body}</Text></Pressable>;
}
export const views: HaroViews = { toast: Toast };
`).ok;
		const window = windowHost({
			name: "toast-test", font: chromeWindowFont(), family: CHROME_FONT_FAMILY,
			pixelWidth: (): int32 => 900, pixelHeight: (): int32 => 600,
			requestFrame: (): void => {}, dirty: (): void => {},
			setImeRect: (x: int32, y: int32, w: int32, h: int32): void => {},
			setCursor: null, opened: (a: WindowArea): void => { area = a; },
			released: (a: WindowArea): void => {},
		});
		dispose = render((h, parent, before): void => App(v, views)(h, parent, before),
			window, windowNode("window"));
		const mounted = area as WindowArea | null;
		assert mounted !== null;
		if (mounted === null) { return; }
		const vh = mounted.vh;
		const draw = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
			vh.layout(900.0, 600.0);
		};
		v.notify("Before", "stock");
		assert stock.join(",") === "Before: stock";
		const loaded = views.reload();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		assert await until((): boolean => {
			draw();
			return focusedIs(v, 2) && v.focusedModel()?.grid !== null;
		});
		v.redraw();
		draw();
		const typeZ = (): void => {
			const key = neonEvent("keydown");
			key.code = "KeyZ";
			key.key = "KeyZ";
			key.text = "z";
			vh.keyDown(key);
			draw();
		};
		const before = seqOf(fake, 2);
		typeZ();
		assert await until((): boolean => seqOf(fake, 2) == before + 1), "the pane takes keys before any toast";
		v.notify("Window", "message");
		draw();
		assert stock.length == 1;
		const item = viewText(vh.snapshot(), "Window: message");
		assert item !== null;
		if (item === null) { return; }
		assert item.w > 0 && item.h > 0, `toast bounds: ${item.w}x${item.h}`;
		const x = item.x + item.w / 2;
		const y = item.y + item.h / 2;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		draw();
		assert viewText(vh.snapshot(), "Window: message") === null;
		assert viewText(vh.snapshot(), "Guest: message") !== null;
		typeZ();
		assert await until((): boolean => seqOf(fake, 2) == before + 2), "the pane keeps keys after a toast click";
		assert writeFile(file, `import { HaroViews } from "haro/views";
export const views: HaroViews = {};
`).ok;
		const removed = views.reload();
		assert removed.ok, removed.ok ? "" : removed.error;
		draw();
		assert viewText(vh.snapshot(), "Guest: message") === null;
		v.notify("After", "stock");
		assert stock.join(",") === "Before: stock,After: stock";
	} finally {
		dispose();
		views.close();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

function emptyTexts(node: DevNode): int32 {
	let count: int32 = node.tag !== "view" && node.text === "" && node.children.length == 0 ? 1 : 0;
	for (const child of node.children) { count += emptyTexts(child); }
	return count;
}

test "a pane split on a server draws its cursor trail layer as soon as it runs, as a remounted pane does" {
	registerChromeFont();
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const host = hostOf(new Notes());
	host.fontFamily = CHROME_FONT_FAMILY;
	const v = WorkspaceView.open(host, defaults(), "", null, null, null, link, got.value);
	let dispose: () => void = (): void => {};
	try {
		let area: WindowArea | null = null;
		const window = windowHost({
			name: "trail-test", font: chromeWindowFont(), family: CHROME_FONT_FAMILY,
			pixelWidth: (): int32 => 900, pixelHeight: (): int32 => 600,
			requestFrame: (): void => {}, dirty: (): void => {},
			setImeRect: (x: int32, y: int32, w: int32, h: int32): void => {},
			setCursor: null, opened: (a: WindowArea): void => { area = a; },
			released: (a: WindowArea): void => {},
		});
		dispose = render((h, parent, before): void => App(v, null)(h, parent, before),
			window, windowNode("window"));
		const mounted = area as WindowArea | null;
		assert mounted !== null;
		if (mounted === null) { return; }
		const vh = mounted.vh;
		const draw = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
		};
		assert await until((): boolean => { draw(); return runningIds(v) == "1,2"; });
		v.windowAction(Action.SplitRight);
		assert await until((): boolean => { draw(); return runningIds(v) == "1,2,3" && v.layout().panes.length == 3; });
		draw();
		const split = emptyTexts(vh.snapshot());
		v.windowAction(Action.TogglePaneZoom);
		assert await until((): boolean => { draw(); return v.layout().panes.length == 1; });
		v.windowAction(Action.TogglePaneZoom);
		assert await until((): boolean => { draw(); return v.layout().panes.length == 3; });
		draw();
		const remounted = emptyTexts(vh.snapshot());
		assert split == remounted, `the split pane's trail layer is missing: ${split} layers after the split, ${remounted} after a remount`;
	} finally {
		dispose();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

test "the stock link opener opens a web link and refuses a link to a program" {
	const host = hostOf(new Notes());
	const opened: string[] = [];
	host.openLink = (uri: string): void => { opened.push(uri); };
	openChecked(host, "https://example.com/a");
	openChecked(host, "file:///c:/x.exe");
	assert opened.join(",") == "https://example.com/a", opened.join(",");
}

test "a guest terminal menu targets the clicked pane and leaves the stock menu available" {
	registerChromeFont();
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const host = hostOf(new Notes());
	host.fontFamily = CHROME_FONT_FAMILY;
	const v = WorkspaceView.open(host, defaults(), "", null, null, null, link, got.value);
	const file = join(path.slice(0, path.lastIndexOf("/")), "views.ms");
	const views = new UserViews({
		file, api: `${cwd()}/assets/haro`, neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	});
	let area: WindowArea | null = null;
	let dispose: () => void = (): void => {};
	try {
		assert writeFile(file, `import { HaroViews, NeonNode, NeonEvent, Text, Pressable, ViewProps, TerminalMenuProps } from "haro/views";
import { AppCommandKind } from "haro/surface";
function Menu(props: ViewProps): NeonNode {
	const decoded = JSON.parse<TerminalMenuProps>(props.input ?? "{}");
	if (!decoded.ok) { throw new Error(decoded.error); }
	const target = decoded.value;
	return <Pressable style={{height: 32}} onPress={(e: NeonEvent): void => {
		props.haro.run({ kind: AppCommandKind.DismissPaneMenu });
		props.haro.run({ kind: AppCommandKind.SwapPanes, pane: target.at, target: target.active });
	}}><Text>{\`Swap pane \${target.at.pane as int32} with \${target.active as int32}\`}</Text></Pressable>;
}
export const views: HaroViews = { terminalMenu: Menu };
`).ok;
		const errors: string[] = [];
		views.onError = (message: string): void => { errors.push(message); };
		const loaded = views.reload();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const window = windowHost({
			name: "menu-test", font: chromeWindowFont(), family: CHROME_FONT_FAMILY,
			pixelWidth: (): int32 => 900, pixelHeight: (): int32 => 600,
			requestFrame: (): void => {}, dirty: (): void => {},
			setImeRect: (x: int32, y: int32, w: int32, h: int32): void => {},
			setCursor: null, opened: (a: WindowArea): void => { area = a; },
			released: (a: WindowArea): void => {},
		});
		dispose = render((h, parent, before): void => App(v, views)(h, parent, before),
			window, windowNode("window"));
		const mounted = area as WindowArea | null;
		assert mounted !== null;
		if (mounted === null) { return; }
		const vh = mounted.vh;
		const layout = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
			vh.layout(900.0, 600.0);
		};
		const clicked: HostPane = { host: v.primary().id, pane: 1 as PaneId };
		assert await until((): boolean => {
			layout();
			return focusedIs(v, 2) && v.paneAt(clicked)?.model.grid !== null;
		});
		const grid = v.paneAt(clicked)!.model.grid!;
		const open = (): void => {
			const rect = grid.getBoundingClientRect();
			assert rect.width > 0 && rect.height > 0;
			const x = (rect.x + rect.width / 2) as float32;
			const y = (rect.y + rect.height / 2) as float32;
			vh.pointerDown(x, y, 2);
			vh.pointerUp(x, y, 2);
			layout();
			const target = v.paneMenu();
			assert target !== null && target.at.host == clicked.host &&
				target.at.pane == clicked.pane && focusedIs(v, 2);
		};
		open();
		const label = "Swap pane 1 with 2";
		assert viewText(vh.snapshot(), label) !== null, errors.join("\n");
		assert viewText(vh.snapshot(), "Split right") === null;
		const escape = neonEvent("keydown");
		escape.code = "Escape";
		vh.keyDown(escape);
		layout();
		assert v.paneMenu() === null;
		open();
		const item = viewText(vh.snapshot(), label);
		assert item !== null;
		if (item === null) { return; }
		const x = item.x + item.w / 2;
		const y = item.y + item.h / 2;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		layout();
		assert v.paneMenu() === null, errors.join("\n");
		assert await until((): boolean => treeIds(v) == "2,1");
		assert v.paneAt(clicked)!.model.grid === grid;
		open();
		assert writeFile(file, `import { HaroViews } from "haro/views";
export const views: HaroViews = {};
`).ok;
		const removed = views.reload();
		assert removed.ok, removed.ok ? "" : removed.error;
		layout();
		assert viewText(vh.snapshot(), label) === null;
		assert viewText(vh.snapshot(), "Split right") !== null;
		assert v.paneAt(clicked)!.model.grid === grid;
		assert errors.length == 0, errors.join("\n");
	} finally {
		dispose();
		views.close();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

test "guest popup Escape stays above terminal input across redraw and stock dialogs" {
	registerChromeFont();
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const host = hostOf(new Notes());
	host.fontFamily = CHROME_FONT_FAMILY;
	const v = WorkspaceView.open(host, defaults(), "", null, null, null, link, got.value);
	const file = join(path.slice(0, path.lastIndexOf("/")), "views.ms");
	const views = new UserViews({
		file, api: `${cwd()}/assets/haro`, neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	});
	let area: WindowArea | null = null;
	let dispose: () => void = (): void => {};
	try {
		assert writeFile(file, `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, openOverlay } from "haro/views";
function Popup(props: ViewProps): NeonNode { return <View><Text>{props.popupId ?? "?"}</Text></View>; }
function Launcher(props: ViewProps): NeonNode {
	return <Pressable style={{width: 140, height: 32}} onPress={(e: NeonEvent): void => {
		const first = openOverlay({ view: "popup", width: 200, modal: true });
		const second = openOverlay({ view: "popup", kind: "popup", width: 120 });
	}}><Text>Launch guest popups</Text></Pressable>;
}
export const views: HaroViews = { topBar: Launcher, popup: Popup };
`).ok;
		const errors: string[] = [];
		views.onError = (message: string): void => { errors.push(message); };
		const loaded = views.reload();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const window = windowHost({
			name: "popup-test", font: chromeWindowFont(), family: CHROME_FONT_FAMILY,
			pixelWidth: (): int32 => 900, pixelHeight: (): int32 => 600,
			requestFrame: (): void => {}, dirty: (): void => {},
			setImeRect: (x: int32, y: int32, w: int32, h: int32): void => {},
			setCursor: null, opened: (a: WindowArea): void => { area = a; },
			released: (a: WindowArea): void => {},
		});
		dispose = render((h, parent, before): void => App(v, views)(h, parent, before),
			window, windowNode("window"));
		const mounted = area as WindowArea | null;
		assert mounted !== null;
		if (mounted === null) { return; }
		const vh = mounted.vh;
		const layout = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
		};
		const press = (code: string, text: string = ""): void => {
			const e = neonEvent("keydown");
			e.code = code;
			e.key = code;
			e.text = text;
			vh.keyDown(e);
			layout();
		};
		assert await until((): boolean => {
			layout();
			return v.focusedModel()?.grid !== null && v.focusedModel() !== null;
		});
		v.redraw();
		layout();
		const pane = v.layout().focused as int32;
		const before = seqOf(fake, pane);
		press("KeyZ", "z");
		assert await until((): boolean => seqOf(fake, pane) == before + 1);
		const launcher = viewText(vh.snapshot(), "Launch guest popups");
		assert launcher !== null, errors.join("\n");
		if (launcher === null) { return; }
		const x = launcher.x + launcher.w / 2.0;
		const y = launcher.y + launcher.h / 2.0;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		layout();
		assert views.popups().length == 2, errors.join("\n");
		const dialog = viewText(vh.snapshot(), "p0");
		const popup = viewText(vh.snapshot(), "p1");
		assert dialog !== null && popup !== null;
		if (dialog === null || popup === null) { return; }
		assert Math.abs(dialog.x - 351.0) <= 2.0 && Math.abs(dialog.y + dialog.h / 2.0 - 300.0) <= 2.0,
			`a dialog sits in the middle: ${dialog.x},${dialog.y} ${dialog.w}x${dialog.h}`;
		assert Math.abs(popup.x - (x + 1.0)) <= 2.0 && Math.abs(popup.y - (y + 1.0)) <= 2.0,
			`a popup opens at the pointer ${x},${y}: ${popup.x},${popup.y}`;
		v.redraw();
		layout();
		v.askHost();
		layout();
		assert v.hostDialog.ask() == HostAsk.Pick;
		press("Escape");
		assert v.hostDialog.ask() == HostAsk.Closed, "Escape closes the stock host picker";
		assert views.popups().length == 2;
		v.run({ kind: AppCommandKind.AddHost });
		layout();
		assert v.hostDialog.ask() == HostAsk.Add;
		press("Escape");
		assert v.hostDialog.ask() == HostAsk.Closed, "Escape closes the stock add-host dialog";
		assert views.popups().length == 2;
		v.confirm.ask({ what: Closing.Window, program: "vim", count: 1 }, 8, 900);
		layout();
		assert v.confirm.visible();
		press("Escape");
		assert !v.confirm.visible(), "Escape closes stock confirmation";
		assert views.popups().length == 2;
		press("Escape");
		assert views.popups().length == 1 && views.popups()[0].id === "p0";
		v.redraw();
		layout();
		press("Escape");
		assert views.popups().length == 0;
		press("KeyE", "e");
		assert await until((): boolean => seqOf(fake, pane) >= before + 2);
		assert seqOf(fake, pane) == before + 2 && await shows(v, pane, "ze");
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		layout();
		assert views.popups().length == 2;
		vh.pointerDown(850.0, 550.0, 1);
		vh.pointerUp(850.0, 550.0, 1);
		layout();
		assert views.popups().length == 1 && views.popups()[0].overlay.kind == "dialog", "a press beside a popup closes it";
		vh.pointerDown(850.0, 550.0, 1);
		vh.pointerUp(850.0, 550.0, 1);
		layout();
		assert views.popups().length == 1, "a press beside a modal dialog keeps it";
		press("Escape");
		assert views.popups().length == 0, "Escape closes the modal dialog";
		assert errors.length == 0, errors.join("\n");
	} finally {
		dispose();
		views.close();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

test "closing a server pane asks first only when the server says its shell runs a program" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	fake.busyPanes = [2 as PaneId];
	const notes = new Notes();
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	assert got.ok;
	if (!got.ok) { return; }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	v.askClosePane({ host: 0 as HostId, pane: 1 as PaneId });
	assert await until((): boolean => runningIds(v) == "2"), runningIds(v);
	assert !v.confirm.visible();
	v.askClosePane({ host: 0 as HostId, pane: 2 as PaneId });
	assert await until((): boolean => v.confirm.visible());
	assert runningIds(v) == "2";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "the first window of a fresh real server shows its first shell's opening output" {
	when (!windows) {
		const path = freshPath();
		const started = await Server.start({
			launch: {
				command: "printf 'opening%swords\\n' -; exec sh",
				shellScripts: null,
				startIn: null,
				originCwd: false,
			},
			socket: path,
			dividerCells: { cols: 1, rows: 1 },
			tailnet: null,
			screenLimit: MAX_SCREEN_BYTES,
			log: (line: string): void => {},
			kept: "",
			resumeAgents: false,
			resumeAfterMs: 0,
		});
		assert started.ok;
		if (!started.ok) { return; }
		const notes = new Notes();
		const link = await linked(path);
		const got = await attach(link, vtBuild(), 80, 24, 5000);
		assert got.ok;
		if (!got.ok) { return; }
		const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
		await v.attachTo(link, got.value);
		assert await shows(v, 1, "opening-words"), await screenOf(v, 1);
		await v.detachPanes();
		started.value.stop(0);
		const _done = await started.value.finished;
		cleanUp(path);
	}
}

async function screenAt(v: WorkspaceView, at: HostPane): Promise<string> {
	const pane = v.paneAt(at);
	if (pane === null) { return "<no pane>"; }
	const _frame = await pane.shell.frame();
	const shot = await pane.shell.snapshot();
	return shot === null ? "<no screen>" : shot.bytes.asString();
}

async function showsAt(v: WorkspaceView, at: HostPane, wanted: string): Promise<boolean> {
	const start = performance.now();
	while (performance.now() - start < WAIT_MS) {
		if ((await screenAt(v, at)).includes(wanted)) { return true; }
		await sleepAsync(5);
	}
	return false;
}

function at(h: LinkedHost, pane: int32): HostPane {
	return { host: h.id, pane: pane as PaneId };
}

function seqOf(fake: FakeServer, pane: int32): uint64 {
	return fake.paneOf(pane as PaneId)?.seq ?? (99 as uint64);
}

interface TwoHosts {
	v: WorkspaceView;
	notes: Notes;
	local: FakeServer;
	remote: FakeServer;
	paths: string[];
	build: LinkedHost;
}

async function twoHosts(): Promise<TwoHosts> {
	const localPath = freshPath();
	const remotePath = freshPath();
	const local = fakeWithTwoPanes(localPath);
	const remote = fakeWithTwoPanes(remotePath);
	remote.paneOf(1 as PaneId)?.vt.writeText("remote-marker\r\n");
	const notes = new Notes();
	const link = await linked(localPath);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	if (!got.ok) { throw new Error(`attach: ${got.error.why}`); }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	const build = v.addRemote("build", dialUnix(remotePath));
	v.retryNow(build);
	return { v: v, notes: notes, local: local, remote: remote, paths: [localPath, remotePath], build: build };
}

async function closeAll(t: TwoHosts): Promise<void> {
	await t.v.quit();
	t.local.close();
	t.remote.close();
	for (const p of t.paths) { cleanUp(p); }
}

test "choosing an agent on another machine shows that machine, focuses the agent's pane and closes the finder" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	assert v.shownHost().id == v.primary().id;
	const tab = b.w.tabs[0];
	const other = b.panes.running.find((r: RunningPane): boolean => r.id != tab.focused);
	assert other !== null;
	if (other === null) { return; }
	v.run({ kind: AppCommandKind.FindAgent });
	flush();
	assert v.agentFinder() !== null;
	v.run({ kind: AppCommandKind.ChooseAgent, pane: { host: b.id, pane: other.id } });
	assert v.agentFinder() === null;
	assert v.shownHost().id == b.id;
	assert await until((): boolean => v.layout().focused == other.id);
	assert t.notes.fatal == "";
	await closeAll(t);
}

test "choosing another machine's session in the sidebar draws that machine's panes" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	v.selectTab({ host: b.id, tab: b.w.tabs[0].id });
	v.windowAction(Action.SplitRight);
	assert await until((): boolean => v.layout().panes.length == 3);
	v.run({ kind: AppCommandKind.SelectSession,
		session: { host: v.primary().id, session: v.primary().w.sessions[0].id } });
	assert v.shownHost().id == v.primary().id;
	assert await until((): boolean => v.layout().panes.length == 2);
	assert t.notes.fatal == "";
	await closeAll(t);
}

test "two servers' tabs list grouped by host, typing reaches its own server, and equal pane ids stay apart" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	const hosts = v.sidebarHosts();
	assert hosts.length == 2;
	assert hosts[0].label == "local" && hosts[0].header && hosts[0].tabs.length == 1;
	assert hosts[1].label == "build" && hosts[1].state == "" && hosts[1].tabs.length == 1;
	const local1 = at(v.primary(), 1);
	const remote1 = at(b, 1);
	assert !(local1 == remote1);
	assert await showsAt(v, local1, "one-marker");
	assert await showsAt(v, remote1, "remote-marker");
	assert !(await screenAt(v, local1)).includes("remote-marker");

	v.paneAt(remote1)?.model.io.text("to-remote\r", 0);
	assert await until((): boolean => seqOf(t.remote, 1) == 1);
	assert seqOf(t.local, 1) == 0;
	assert await showsAt(v, remote1, "to-remote");
	v.paneAt(local1)?.model.io.text("to-local\r", 0);
	assert await until((): boolean => seqOf(t.local, 1) == 1);
	assert seqOf(t.remote, 1) == 1;

	v.selectTab({ host: b.id, tab: b.w.tabs[0].id });
	assert v.shownHost().id == b.id;
	assert v.tabs()[1].tabs[0].active && !v.tabs()[0].tabs[0].active;
	v.windowAction(Action.SplitRight);
	assert await until((): boolean => t.remote.panes.length == 3 && b.panes.running.length == 3);
	assert t.local.panes.length == 2;
	const firstRemote = b.w.tabs[0].id;
	v.run({ kind: AppCommandKind.NewTab, host: b.id });
	assert await until((): boolean => b.w.tabs.length == 2);
	const secondRemote = b.w.tabs[1].id;
	v.windowAction(Action.GotoTab1);
	assert await until((): boolean => {
		const active = b.w.active;
		return active !== null && active == firstRemote;
	});
	assert v.shownHost().id == b.id;
	v.windowAction(Action.NextTab);
	assert await until((): boolean => {
		const active = b.w.active;
		return active !== null && active == secondRemote;
	});
	assert v.shownHost().id == b.id;
	v.run({ kind: AppCommandKind.SelectTab,
		tab: { host: v.primary().id, tab: v.primary().w.tabs[0].id } });
	assert v.shownHost().id == v.primary().id;
	assert t.notes.fatal == "";
	await closeAll(t);
}

test "a dropped server's tabs stay listed offline while the other works, and its reconnect rebuilds its screens" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	t.remote.latest?.close();
	assert await until((): boolean => b.state == LinkState.Offline);
	const down = v.sidebarHosts()[1];
	assert down.state == "offline" && !down.live && down.tabs.length == 1;
	assert down.reason != "";

	v.paneAt(at(v.primary(), 2))?.model.io.text("still-local\r", 0);
	assert await until((): boolean => seqOf(t.local, 2) == 1);

	t.remote.paneOf(1 as PaneId)?.vt.writeText("while-away\r\n");
	assert await until((): boolean => b.state == LinkState.Connected);
	assert v.sidebarHosts()[1].live;
	assert await showsAt(v, at(b, 1), "while-away");
	assert b.panes.running.length == 2;
	await closeAll(t);
}

test "a host whose last pane closes while another host has tabs is not dialed again until a new tab asks" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	for (const p of [1, 2]) { v.sendTo(b, { kind: CommandKind.ClosePane, pane: p as PaneId }); }
	assert await until((): boolean => b.state == LinkState.Offline && b.w.tabs.length == 0);
	assert b.reason == "no shells", b.reason;
	await sleepAsync(1500);
	assert b.link === null && b.retry === null && b.state == LinkState.Offline;
	assert v.primary().panes.running.length == 2;
	await closeAll(t);
}

test "a server that closes right after its last pane's events is let go, not dialed again" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	for (const p of [1, 2]) {
		t.remote.endPane(p as PaneId, { kind: MessageKind.Exited, pane: p as PaneId, code: 0 });
	}
	t.remote.latest?.finish();
	assert await until((): boolean => b.state == LinkState.Offline && b.w.tabs.length == 0);
	await sleepAsync(1500);
	assert b.reason == "no shells", b.reason;
	assert b.link === null && b.retry === null && b.state == LinkState.Offline;
	await closeAll(t);
}

test "a resize refits selected sessions before any server answers and preserves other sessions" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	const local = v.primary();
	const first = local.w.tabs[0].id;
	v.sendTo(local, { kind: CommandKind.NewSession, name: "Background" });
	assert await until((): boolean => local.w.sessions.length == 2);
	const background = local.w.sessions[1].id;
	v.run({ kind: AppCommandKind.SelectTab, tab: { host: local.id, tab: first } });
	assert await until((): boolean => {
		const active = local.w.active;
		return active !== null && active == first;
	});
	const backgroundCols = local.w.sessionWith(background)?.cols ?? 0;
	const backgroundRows = local.w.sessionWith(background)?.rows ?? 0;
	assert backgroundCols > 0 && backgroundRows > 0;
	v.cols = 160;
	v.rows = 48;
	v.fitAll();
	assert local.w.sessionWith(background)?.cols == backgroundCols;
	assert local.w.sessionWith(background)?.rows == backgroundRows;
	const wide = v.cols;
	for (const h of [local, b]) {
		const selected = h.w.activeSession();
		assert selected !== null && selected.cols == v.cols && selected.rows == v.rows;
		for (const tab of h.w.tabs) {
			const owner = h.w.sessionWith(tab.session);
			if (owner === null) { throw new Error("tab has no session"); }
			for (const p of tab.layout(owner.cols, owner.rows, h.w.dividerCells)) {
				const shown = h.panes.paneOf(p.pane.id);
				assert shown !== null && shown.model.cols == p.rect.cols && shown.model.rows == p.rect.rows,
					`${h.label} pane ${p.pane.id as int32}: ${shown?.model.cols ?? -1}x${shown?.model.rows ?? -1} != ${p.rect.cols}x${p.rect.rows} of ${wide}`;
			}
		}
	}
	await closeAll(t);
}

test "cursor uses the mounted terminal's position when chrome moves" {
	const t = await twoHosts();
	const v = t.v;
	try {
		assert await until((): boolean =>
			t.build.state == LinkState.Connected &&
			t.build.panes.running.length == 2);
		const e = neonEvent("layout");
		e.width = 800;
		e.height = 450;
		registerChromeFont();
		v.font.setFontFamily(CHROME_FONT_FAMILY);
		flush();
		v.laidOut(e);
		v.redraw();
		const h = v.shownHost();
		if (h === null) { throw new Error("no shown host"); }
		const first = v.layout().panes[0];
		const model = h.panes.paneOf(first.pane.id)?.model ?? null;
		if (model === null) { throw new Error("no first pane model"); }
		let left: float64 = 210;
		let top: float64 = 87;
		const gridHost = mockHost();
		gridHost.measureInWindow = (_node: HostNode):
			Result<MeasureRect, MeasureError> => Result.ok({
				x: left, y: top, width: 240, height: 400,
			});
		model.grid = new ViewHandle(gridHost,
			mockNode("view") as unknown as HostNode, (): boolean => true);
		v.setInset(9);
		flush();
		v.redraw();
		assert model.left() == left;
		assert model.top() == top;
		left += 17;
		top += 11;
		v.redraw();
		assert model.left() == left;
		assert model.top() == top;
	} finally { await closeAll(t); }
}

test "a shown sidebar takes the pane area's spare width, so the pane area holds whole cells" {
	const t = await twoHosts();
	const v = t.v;
	try {
		assert await until((): boolean => t.build.state == LinkState.Connected);
		registerChromeFont();
		v.font.setFontFamily(CHROME_FONT_FAMILY);
		v.sidebarTakesSpare = (): boolean => true;
		v.setSidebarToggled(true);
		flush();
		const area = (width: number): NeonEvent => {
			const e = neonEvent("layout");
			e.width = width;
			e.height = 450;
			return e;
		};
		v.laidOut(area(803.25));
		const cell = v.font.metrics.cellWidth();
		const spare = v.spare();
		const cols = v.cols;
		assert cell > 0 && spare >= 0 && spare < cell, `${spare} of ${cell}`;
		v.laidOut(area(803.25 - spare));
		assert v.cols == cols && Math.abs(v.spare() - spare) < 0.001, `${v.cols}/${cols} ${v.spare()}/${spare}`;
		assert Math.abs(803.25 - spare - 2 * v.inset() - cols * cell) < 0.001,
			`spare ${spare} inset ${v.inset()} cols ${cols} cell ${cell} ratio ${PixelRatio.get()}`;
		v.setSidebarToggled(false);
		flush();
		v.laidOut(area(803.25 + 268));
		assert v.spare() == 0;
	} finally { await closeAll(t); }
}

test "a host that refuses the window shows refused, is not dialed again, and leaves local panes working" {
	const t = await twoHosts();
	const v = t.v;
	const path = freshPath();
	const refusing = listenUnix(path, {
		accepted: (c: Connection): void => {
			c.start((chunk: uint8[]): void => {
				const no = encode({ kind: MessageKind.Refused, reason: "this peer is not allowed" });
				if (no.ok) { const _sent = c.send(no.value); }
				c.finish();
			}, (reason: CloseReason): void => {});
		},
		failed: (): void => {},
	});
	assert refusing.ok;
	const gpu = v.addRemote("gpu", dialUnix(path));
	v.retryNow(gpu);
	assert await until((): boolean => gpu.state == LinkState.Refused);
	assert gpu.reason == "this peer is not allowed", gpu.reason;
	assert gpu.retry === null;
	const row = v.sidebarHosts()[2];
	assert row.label == "gpu" && row.state == "refused";
	v.windowAction(Action.SplitRight);
	assert await until((): boolean => t.local.panes.length == 3 && v.primary().panes.running.length == 3);
	if (refusing.ok) { refusing.value.close(); }
	cleanUp(path);
	await closeAll(t);
}

test "a host that keeps no session opens its new tab as a local pane, scoped apart from the local server's pane 1" {
	const t = await twoHosts();
	const v = t.v;
	const plain = v.addRemote("plain", async (uploading: () => void): Promise<Result<Connection, DialError>> => {
		return Result.err({
			failure: Failure.Unkept,
			why: "no Haro server for this system",
			command: "printf 'plain-%s\\n' shell; exec sh",
		});
	});
	v.retryNow(plain);
	assert await until((): boolean => plain.state == LinkState.Unkept);
	assert v.sidebarHosts()[2].state == "no session keeping";
	v.newTabOn(plain.id);
	assert await until((): boolean => plain.panes.running.length == 1 && v.shownHost().id == plain.id);
	assert await showsAt(v, at(plain, 1), "plain-shell");
	assert !(await screenAt(v, at(v.primary(), 1))).includes("plain-shell");
	await closeAll(t);
}

function hostLabelled(v: WorkspaceView, label: string): LinkedHost | null {
	return v.hosts.find((h: LinkedHost): boolean => h.label == label) ?? null;
}

async function opened(notes: Notes, path: string): Promise<WorkspaceView> {
	const link = await linked(path);
	const got = await attach(link, vtBuild(), 80, 24, 5000);
	if (!got.ok) { throw new Error(`attach: ${got.error.why}`); }
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null, link, got.value);
	v.connect();
	await v.attachTo(link, got.value);
	return v;
}

test "Tab rename targets its owner and empty names restore numeric labels" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const _created = fake.apply({ kind: CommandKind.NewTab });
	assert fake.w.tabs.length == 2;
	const v = await opened(new Notes(), path);
	try {
		const h = v.surface();
		const at = { host: 0 as HostId, tab: fake.w.tabs[0].id };
		assert h.hosts()[0].tabs[0].title == "1";
		assert h.hosts()[0].tabs[1].title == "2";
		h.run({ kind: AppCommandKind.BeginTabRename, tab: at });
		flush();
		let copy = h.tabRename();
		assert copy !== null && copy.title == "";
		if (copy !== null) { copy.tab = 999 as TabId; }
		const stillEditing = h.tabRename();
		assert stillEditing !== null;
		if (stillEditing !== null) { assert stillEditing.tab == at.tab; }
		h.run({ kind: AppCommandKind.SelectTab,
			tab: { host: at.host, tab: fake.w.tabs[1].id } });
		h.run({ kind: AppCommandKind.SetTabTitle, tab: at, title: "Compile" });
		assert await until((): boolean =>
			h.hosts()[0].tabs[0].title == "Compile");
		assert fake.w.tabs[0].title == "Compile";
		assert fake.w.tabs[1].title === null;
		flush();
		assert h.tabRename() === null;
		h.run({ kind: AppCommandKind.SetTabTitle, tab: at, title: "" });
		assert await until((): boolean => h.hosts()[0].tabs[0].title == "1");
		h.run({ kind: AppCommandKind.RenameTab });
		flush();
		const keyboardEditing = h.tabRename();
		assert keyboardEditing !== null;
		if (keyboardEditing !== null) {
			assert keyboardEditing.tab == fake.w.tabs[1].id;
		}
		h.run({ kind: AppCommandKind.CancelTabRename });
		flush();
		assert h.tabRename() === null;
		h.run({ kind: AppCommandKind.SetTabTitle,
			tab: { host: 999 as HostId, tab: at.tab }, title: "foreign" });
		assert fake.w.tabs[0].title === null;
	} finally { await v.quit(); fake.close(); cleanUp(path); }
}

test "the surface reads live queries and runs the same window dispatch" {
	const v = WorkspaceView.open(hostOf(new Notes()), defaults(), "", null, null, null);
	try {
		const tab: SidebarTab = {
			id: 1, session: 1, title: "shell", active: true, attention: false,
			panes: [{ id: 1, title: "shell", cwd: "~", branch: "", focused: true, badge: "", argv: [] }],
		};
		v.setTabs([{
			id: 0, label: "local", state: "", latency: "", reason: "",
			header: true, shown: true, live: true, tabs: [tab],
			sessions: [{ id: 1, name: "Session 1", named: true,
				cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false, active: true, tabs: [tab] }],
			agents: [], metadataError: "",
		}]);
		flush();
		assert v.sidebarShown();
		v.setSidebarWanted(false);
		flush();
		assert !v.sidebarShown();
		v.setSidebarWanted(true);
		flush();
		assert v.sidebarShown();
		const h = v.surface();
		v.setChrome({ ...v.chrome(), sidebarCols: 31, accent: "#123456" });
		flush();
		assert h.sidebarCols() == 31;
		assert h.theme().accent == "#123456";
		assert h.frame().host == v.shown();
		let frame = h.frame();
		frame.look.divider = "changed";
		assert v.look().divider != "changed";
		const missing = { host: v.shown(), pane: 999 as PaneId };
		assert h.notice(missing) === null;
		h.run({ kind: AppCommandKind.DismissNotice, pane: missing });
		assert h.notice(missing) === null;
		const shown = v.sidebarShown();
		h.run({ kind: AppCommandKind.ToggleSidebar });
		flush();
		assert v.sidebarShown() != shown;
		v.run({ kind: AppCommandKind.ConfirmClose });
		assert !v.quitting;
		v.confirm.setVisible(true);
		v.run({ kind: AppCommandKind.CancelClose });
		assert !v.confirm.visible() && !v.quitting;
	} finally { await v.quit(); }
}

test "a dragged sidebar width stays through a config reload until the config changes it" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		v.connect();
		const h = v.surface();
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 0 });
		assert h.sidebarCols() == 1;
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 9999 });
		assert h.sidebarCols() == 200;
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 30 });
		registerChromeFont();
		const family = CHROME_FONT_FAMILY;
		let padded = defaults();
		padded.padding = 3;
		notes.configured({ outcome: ConfigOutcome.Loaded, config: padded, family: family, error: "" });
		assert h.sidebarCols() == 30, `${h.sidebarCols()}`;
		let wider = defaults();
		wider.sidebarWidth = 40;
		notes.configured({ outcome: ConfigOutcome.Loaded, config: wider, family: family, error: "" });
		assert h.sidebarCols() == 40, `${h.sidebarCols()}`;
	} finally { await v.quit(); }
}

test "a view's keys and resume follow a reload that changes only them" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		v.connect();
		const h = v.surface();
		const zooms = (): int32 =>
			h.keys().filter((k: KeyEntry): boolean => k.action == "toggle_pane_zoom").length as int32;
		const before = zooms();
		let seen: string[] = [];
		createEffect(
			(): string => `${zooms()} ${h.resume().on}`,
			(now: string, was: string | null): Cleanup | null => { seen.push(now); return null; },
		);
		flush();
		const changed = parse(`{"keybinds":[{"keys":"ctrl+k","action":"toggle_pane_zoom"}],"agentResume":false}`);
		assert changed.ok, changed.ok ? "" : changed.error;
		registerChromeFont();
		notes.configured({ outcome: ConfigOutcome.Loaded, config: changed.value, family: CHROME_FONT_FAMILY, error: "" });
		flush();
		assert seen.join(",") == `${before} true,${before + 1} false`, seen.join(",");
	} finally { await v.quit(); }
}

test "the Dock badge counts agents that need the person and clears when none do" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		v.connect();
		const agent = (pane: int32, state: ProgramState): SidebarAgent => ({
			id: "", pane: pane, session: 1, sessionName: "Work", repo: "", title: "",
			app: "Pi", state: state, need: ProgramNeed.None, progress: -1, message: "",
			focused: false,
		});
		const machine = (agents: SidebarAgent[]): SidebarHost => ({
			id: 0, label: "local", state: "", latency: "", reason: "", header: true,
			shown: true, live: true, tabs: [], sessions: [], agents: agents, metadataError: "",
		});
		v.setTabs([machine([agent(1, ProgramState.Blocked), agent(2, ProgramState.Done),
			agent(3, ProgramState.Working), agent(4, ProgramState.Idle), agent(5, ProgramState.Error)])]);
		flush();
		v.setTabs([machine([agent(1, ProgramState.Blocked), agent(2, ProgramState.Idle),
			agent(3, ProgramState.Working), agent(4, ProgramState.Idle), agent(5, ProgramState.Error)])]);
		flush();
		v.setTabs([machine([agent(3, ProgramState.Working)])]);
		flush();
		assert notes.badges.join(",") == "3,2,0", notes.badges.join(",");
	} finally { await v.quit(); }
}

test "the surface reads the title strip from the window and a drag reaches the host" {
	const notes = new Notes();
	notes.strip = { height: 32, leading: 69 };
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		const h = v.surface();
		assert h.titleBar().height == 32 && h.titleBar().leading == 69;
		h.run({ kind: AppCommandKind.StartWindowDrag });
		assert notes.drags == 1;
		h.run({ kind: AppCommandKind.TitleBarDoubleClick });
		assert notes.zooms == 1 && notes.drags == 1;
	} finally { await v.quit(); }
}

test "a view command from the surface or a keybind reaches the views, and a refusal is noted" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		v.surface().run({ kind: AppCommandKind.ViewCommand, view: "sidebar", command: "refresh" });
		v.viewCommand("statusBar.toggle");
		assert notes.viewCommands.join(",") == "sidebar.refresh,statusBar.toggle", notes.viewCommands.join(",");
		notes.viewRefusal = "sidebar.refresh: views.ms gives no sidebar view";
		v.viewCommand("sidebar.refresh");
		assert notes.lines.includes(notes.viewRefusal), notes.lines.join("|");
	} finally { await v.quit(); }
}

test "the agent finder opens on the focused agent, filters, steps around and closes" {
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		v.connect();
		const h = v.surface();
		const agent = (pane: int32, title: string, focused: boolean): SidebarAgent => ({
			id: "", pane: pane, session: 1, sessionName: "Work", repo: "", title: title,
			app: "Pi", state: ProgramState.Idle, need: ProgramNeed.None, progress: -1, message: "",
			focused: focused,
		});
		v.setTabs([{
			id: 0, label: "local", state: "", latency: "", reason: "", header: true,
			shown: true, live: true, tabs: [], sessions: [], metadataError: "", home: "",
			agents: [agent(1, "tests", false), agent(2, "docs", true), agent(3, "build", false)],
		}]);
		flush();
		assert h.agentFinder() === null;
		v.run({ kind: AppCommandKind.FindAgent });
		flush();
		assert h.agentFinder()?.picked == 1 && h.agentFinder()?.filter == "";
		h.run({ kind: AppCommandKind.StepAgent, by: 2 });
		flush();
		assert h.agentFinder()?.picked == 0;
		h.run({ kind: AppCommandKind.StepAgent, by: -1 });
		flush();
		assert h.agentFinder()?.picked == 2;
		h.run({ kind: AppCommandKind.FilterAgents, filter: "t" });
		flush();
		assert h.agentFinder()?.filter == "t" && h.agentFinder()?.picked == 0;
		h.run({ kind: AppCommandKind.StepAgent, by: 1 });
		flush();
		assert h.agentFinder()?.picked == 0;
		h.run({ kind: AppCommandKind.DismissAgentFinder });
		flush();
		assert h.agentFinder() === null;
		h.run({ kind: AppCommandKind.FilterAgents, filter: "stale" });
		flush();
		h.run({ kind: AppCommandKind.StepAgent, by: 1 });
		flush();
		assert h.agentFinder() === null;
		v.run({ kind: AppCommandKind.FindAgent });
		flush();
		assert h.agentFinder() !== null;
		v.run({ kind: AppCommandKind.FindAgent });
		flush();
		assert h.agentFinder() === null, "the finder's own key closes it";
		assert notes.fatal == "";
	} finally { await v.quit(); }
}

test "host dialog commands keep a rejected submission open and close a saved one" {
	const notes = new Notes();
	notes.book = freshPath() + ".hosts";
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		const h = v.surface();
		v.run({ kind: AppCommandKind.AddHost });
		flush();
		assert h.hostDialog().ask == HostAsk.Add;
		h.run({ kind: AppCommandKind.EditHostLabel, label: "draft" });
		h.run({ kind: AppCommandKind.EditHostAddress, address: "user@draft" });
		flush();
		assert h.hostDialog().label == "draft" && h.hostDialog().address == "user@draft";
		h.run({ kind: AppCommandKind.StepHostChoice, by: 1 });
		assert h.hostDialog().picked == 0;
		v.run({ kind: AppCommandKind.SubmitHost, label: "", address: "build" });
		flush();
		assert v.hostDialog.ask() == HostAsk.Add;
		assert v.hostDialog.error() == "A host needs a label.";
		v.run({
			kind: AppCommandKind.SubmitHost, label: "build", address: freshPath(),
		});
		flush();
		assert v.hostDialog.ask() == HostAsk.Closed;
		assert v.hostDialog.error() == "";
		h.run({ kind: AppCommandKind.EditHostLabel, label: "stale" });
		assert h.hostDialog().label == "draft";
		assert v.kept.length == 1 && v.kept[0].label == "build";
		const kept = readKept(notes.book);
		assert kept.ok && kept.value.length == 1;
		v.run({ kind: AppCommandKind.PickHost });
		flush();
		assert v.hostDialog.ask() == HostAsk.Pick;
		const count = h.hostDialog().choices.length as int32;
		assert count > 1;
		h.run({ kind: AppCommandKind.StepHostChoice, by: -1 });
		flush();
		assert h.hostDialog().picked == count - 1;
		h.run({ kind: AppCommandKind.StepHostChoice, by: 1 });
		flush();
		assert h.hostDialog().picked == 0;
		v.run({ kind: AppCommandKind.DismissHostDialog });
		flush();
		assert v.hostDialog.ask() == HostAsk.Closed;
	} finally {
		await v.quit();
		cleanUp(notes.book);
	}
}

test "a host added from the window is kept, comes back with its panes in the next window, loses to config on a label, and can be removed" {
	const localPath = freshPath();
	const remotePath = freshPath();
	const local = fakeWithTwoPanes(localPath);
	const remote = fakeWithTwoPanes(remotePath);
	remote.paneOf(1 as PaneId)?.vt.writeText("kept-marker\r\n");
	const notes = new Notes();
	notes.book = join(join(tmpDir(), `haro-book-${Date.now()}`), "hosts.json");

	const first = await opened(notes, localPath);
	assert first.addHost("build", remotePath) == "";
	const kept = readKept(notes.book);
	assert kept.ok && kept.value.length == 1 && kept.value[0].address == remotePath;
	await first.quit();

	const again = await opened(notes, localPath);
	again.addHosts([]);
	const back = hostLabelled(again, "build");
	assert back !== null;
	if (back === null) { return; }
	again.retryNow(back);
	assert await until((): boolean => back.state == LinkState.Connected && back.panes.running.length == 2);
	assert await showsAt(again, at(back, 1), "kept-marker");
	await again.quit();

	const configured = await opened(notes, localPath);
	configured.addHosts([{ label: "build", address: "other" }]);
	assert configured.hosts.filter((h: LinkedHost): boolean => h.label == "build").length == 1;
	assert configured.kept.length == 0;
	await configured.quit();

	const last = await opened(notes, localPath);
	last.addHosts([]);
	const gone = hostLabelled(last, "build");
	assert gone !== null;
	if (gone !== null) { await last.removeHost(gone.id); }
	assert hostLabelled(last, "build") === null;
	const left = readKept(notes.book);
	assert left.ok && left.value.length == 0;
	await last.quit();
	const after = await opened(notes, localPath);
	after.addHosts([]);
	assert after.hosts.length == 1;
	await after.quit();

	assert notes.fatal == "";
	local.close();
	remote.close();
	cleanUp(localPath);
	cleanUp(remotePath);
	cleanUp(notes.book);
}

test "an in-process host whose last pane closed stays live, so a new tab on it opens and renames" {
	const remotePath = freshPath();
	const remote = fakeWithTwoPanes(remotePath);
	const notes = new Notes();
	const v = WorkspaceView.open(hostOf(notes), defaults(), "", null, null, null);
	try {
		v.connect();
		const local = v.primary();
		v.newTabOn(local.id);
		assert await until((): boolean => local.panes.running.length == 1);
		const far = v.addRemote("far", dialUnix(remotePath));
		v.retryNow(far);
		assert await until((): boolean => far.state == LinkState.Connected && far.w.tabs.length > 0);
		v.sendTo(local, { kind: CommandKind.ClosePane, pane: local.panes.running[0].id });
		assert await until((): boolean => local.w.tabs.length == 0);
		assert local.state == LinkState.InProcess, local.state.toString();
		v.newTabOn(local.id);
		assert await until((): boolean => local.panes.running.length == 1 && v.shownHost().id == local.id);
		flush();
		const s = v.surface();
		const at = { host: local.id, tab: local.w.tabs[0].id };
		s.run({ kind: AppCommandKind.SetTabTitle, tab: at, title: "again" });
		assert await until((): boolean => local.w.tabs[0].title == "again");
	} finally { await v.quit(); remote.close(); cleanUp(remotePath); }
}

test "a host removed while its dial is still attaching has the new link detached, not attached" {
	const t = await twoHosts();
	const v = t.v;
	const path = freshPath();
	const slow = fakeWithTwoPanes(path);
	let released = false;
	const inner = dialUnix(path);
	const gone = v.addRemote("gone", async (uploading: () => void): Promise<Result<Connection, DialError>> => {
		while (!released) { await sleepAsync(2); }
		return await inner(uploading);
	});
	v.retryNow(gone);
	assert await until((): boolean => gone.dialing);
	await v.removeHost(gone.id);
	released = true;
	assert await until((): boolean => slow.byes == 1);
	assert gone.link === null && gone.panes.running.length == 0;
	assert !v.hosts.includes(gone);
	slow.close();
	cleanUp(path);
	await closeAll(t);
}

test "a server's goodbye detaches the old link, so its connection ends beside the redialled one" {
	const t = await twoHosts();
	const b = t.build;
	assert await until((): boolean => b.state == LinkState.Connected && b.panes.running.length == 2);
	const old = t.remote.latest;
	assert old !== null;
	if (old !== null) { t.remote.send(old, { kind: MessageKind.Bye }); }
	assert await until((): boolean => t.remote.byes == 1);
	await closeAll(t);
}
