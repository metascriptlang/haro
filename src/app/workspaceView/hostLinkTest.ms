import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { flush } from "../../../../neon/src/core/runtime";
import { dialUnix } from "../../client/connect";
import { readKept } from "../../client/hostBook";
import { AppCommandKind } from "../../command/command";
import { DialError, Failure, attach } from "../../client/link";
import { Action } from "../../input/bindings";
import { append } from "../../pty/bytes";
import {
	MAX_SCREEN_BYTES,
	Message,
	MessageKind,
	ScreenFormat,
	encode,
} from "../../server/protocol";
import { Server, start, stop } from "../../server/serve";
import { CloseReason, Connection, listenUnix } from "../../server/transport";
import { vtBuild } from "../../vt/snapshot";
import { writeText } from "../../vt/vt";
import { Axis, PaneId } from "../../workspace/tree";
import { CommandKind } from "../../workspace/workspace";
import { HostAsk } from "../components/features/hosts/hostDialogModel";
import { paneOf } from "../panes";
import { run, windowAction } from "./commands";
import { attachTo, detachPanes, retryNow } from "./hostLink";
import { addHost, addHosts, addRemote, removeHost } from "./hostList";
import { connect } from "./lifecycle";
import { LinkState, LinkedHost } from "./linkedHost";
import { quit } from "./quit";
import { send, sendTo } from "./send";
import { sidebarHosts } from "./sidebarHosts";
import { surface } from "./surface";
import { newTabOn, selectTab } from "./tabCommands";
import { WorkspaceView, paneAt, primary, shownHost } from "./view";
import {
	Notes,
	at,
	attachedView,
	cleanUp,
	closeAll,
	fakeWithTwoPanes,
	focusedIs,
	freshPath,
	linked,
	noted,
	openView,
	runningIds,
	screenAt,
	screenOf,
	seqOf,
	settled,
	shows,
	showsAt,
	treeIds,
	twoHosts,
	until,
} from "./workspaceTestSupport";

function chunkOf(messages: Message[]): uint8[] {
	const chunk: uint8[] = [];
	for (const m of messages) {
		const bytes = encode(m);
		if (!bytes.ok) { throw new Error(`encode: ${bytes.error.toString()}`); }
		chunk.append(bytes.value);
	}
	return chunk;
}

function outputs(
	pane: int32,
	from: uint64,
	count: int32,
	word: string,
): Message[] {
	const out: Message[] = [];
	for (let i: int32 = 0; i < count; i++) {
		const text = `${word}-${i}\r\n`;
		out.push({
			kind: MessageKind.Output,
			pane: pane as PaneId,
			seq: from + (i as uint64),
			bytes: [...text.asBytes()],
		});
	}
	return out;
}

test "a window over a real socket shows the server's panes, sends typing as input, and follows the server's events" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path);
	assert runningIds(v) == "1,2";
	assert treeIds(v) == "1,2";
	assert await shows(v, 1, "one-marker");
	assert await shows(v, 2, "two-marker");

	v.primary()
		.panes.paneOf(1 as PaneId)
		?.model.io.text("typed-in\r", 0);
	assert await shows(v, 1, "typed-in");
	assert fake.paneOf(1 as PaneId)?.seq == 1;

	v.send({
		kind: CommandKind.Split,
		pane: 2 as PaneId,
		axis: Axis.Stacked,
		before: false,
	});
	assert await until(
		(): boolean =>
			runningIds(v) == "1,2,3" && treeIds(v) == "1,2,3" && focusedIs(v, 3),
	);
	v.send({ kind: CommandKind.ClosePane, pane: 1 as PaneId });
	assert await until(
		(): boolean => runningIds(v) == "2,3" && treeIds(v) == "2,3",
	);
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

test "a window shows the server's pane exit and start failure the way an in-process shell does, and the server closes the pane" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path);
	fake.endPane(1 as PaneId, {
		kind: MessageKind.Exited,
		pane: 1 as PaneId,
		code: 3,
	});
	assert await until((): boolean => runningIds(v) == "2" && treeIds(v) == "2"),
		runningIds(v);
	assert notes.lines.includes("pane 1: the shell exited with code 3"),
		notes.lines.join("\n");
	fake.endPane(2 as PaneId, {
		kind: MessageKind.Failed,
		pane: 2 as PaneId,
		reason: "no such shell",
	});
	const allClosed = "the last pane closed";
	assert await until((): boolean => notes.lines.includes(allClosed)),
		notes.lines.join("\n");
	assert notes.lines.includes("pane 2: no such shell"),
		notes.lines.join("\n");
	assert notes.fatal == "";
	fake.close();
	cleanUp(path);
}

test "many outputs that arrive together wake only their pane, as one feed and one frame request" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path);
	assert await shows(v, 1, "one-marker");
	assert await settled(notes);
	const wakes = notes.wakes;
	v.primary().link?.received(chunkOf(outputs(1, 1, 50, "burst")));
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
	const v = await attachedView(notes, path);
	const io = v.primary().panes.paneOf(1 as PaneId)?.model.io ?? null;
	assert io !== null;
	if (io === null) { return; }
	let wanted = "";
	for (let i: int32 = 0; i < 30; i++) {
		io.text(`${i}.`, 0);
		wanted += `${i}.`;
	}
	assert await until((): boolean => seqOf(fake, 1) == 30),
		`${seqOf(fake, 1)} inputs`;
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
	const v = await attachedView(notes, path);
	const typeInto = (text: string): void => {
		v.primary()
			.panes.paneOf(1 as PaneId)
			?.model.io.text(text, 0);
	};
	typeInto("a.");
	assert await until((): boolean => seqOf(fake, 1) == 1),
		`${seqOf(fake, 1)} inputs`;
	const first = fake.latest;
	assert first !== null;
	if (first === null) { return; }
	fake.send(first, { kind: MessageKind.Pause });
	assert await until((): boolean => fake.pausedAnswers == 1),
		"the window did not answer the pause";
	typeInto("b.");
	typeInto("c.");
	await sleepAsync(50);
	assert seqOf(fake, 1) == 1,
		"typing after the pause reached the pausing server";
	first.close();
	assert await until((): boolean => v.primary().link === null),
		"the window did not see its server go";
	const next = await linked(path);
	const again = await attach(next, vtBuild(), 80, 24, 5000);
	assert again.ok;
	if (!again.ok) { return; }
	await v.attachTo(next, again.value);
	assert await until((): boolean => seqOf(fake, 1) == 3),
		`${seqOf(fake, 1)} inputs after the reattach`;
	assert await shows(v, 1, "a.b.c."), await screenOf(v, 1);
	typeInto("d.");
	assert await until((): boolean => seqOf(fake, 1) == 4),
		"typing after the reattach is held";
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a screen in the middle of a pane's output replaces its terminal, answers no query, and later output follows it" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path);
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
	v.primary().link?.received(chunkOf(messages));
	assert await shows(v, 1, "after-1"), await screenOf(v, 1);
	const shown = await screenOf(v, 1);
	assert shown.includes("jumped-marker") && shown.includes("after-0"),
		shown;
	assert !shown.includes("one-marker") && !shown.includes("before-0"),
		shown;
	v.primary().link?.received(chunkOf(outputs(1, 8, 1, "stale")));
	assert await noted(notes, "OutOfOrder"), notes.lines.join("\n");
	await sleepAsync(100);
	assert seqOf(fake, 1) == 0,
		`the replay answered ${seqOf(fake, 1)} times`;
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
		const v = await attachedView(notes, path);
		assert await shows(v, 1, "opening-words"), await screenOf(v, 1);
		await v.detachPanes();
		started.value.stop(0);
		const _done = await started.value.finished;
		cleanUp(path);
	}
}

test "a dropped server's tabs stay listed offline while the other works, and its reconnect rebuilds its screens" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	const shown = b.panes.running.map((r) => r.model);
	t.remote.latest?.close();
	assert await until((): boolean => b.state == LinkState.Offline);
	const down = v.sidebarHosts()[1];
	assert down.state == "offline" && !down.live && down.tabs.length == 1;
	assert down.reason != "";

	v.paneAt(at(v.primary(), 2))?.model.io.text("still-local\r", 0);
	assert await until((): boolean => seqOf(t.local, 2) == 1);

	t.remote.paneOf(1 as PaneId)?.vt.writeText("while-away\r\n");
	assert await until((): boolean => b.state == LinkState.Connected);
	assert shown.length == 2 && shown.every((m): boolean => m.closed);
	assert v.sidebarHosts()[1].live;
	assert await showsAt(v, at(b, 1), "while-away");
	const read = v.surface().paneText;
	assert ((await read(at(b, 1))) ?? "").includes("while-away");
	assert (await read(at(b, 99))) === null;
	assert b.panes.running.length == 2;
	await closeAll(t);
}

test "a host whose last pane closes while another host has tabs is not dialed again until a new tab asks" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	for (const p of [1, 2]) {
		v.sendTo(b, { kind: CommandKind.ClosePane, pane: p as PaneId });
	}
	assert await until(
		(): boolean => b.state == LinkState.Offline && b.w.tabs.length == 0,
	);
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
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	for (const p of [1, 2]) {
		t.remote.endPane(p as PaneId, {
			kind: MessageKind.Exited,
			pane: p as PaneId,
			code: 0,
		});
	}
	t.remote.latest?.finish();
	assert await until(
		(): boolean => b.state == LinkState.Offline && b.w.tabs.length == 0,
	);
	await sleepAsync(1500);
	assert b.reason == "no shells", b.reason;
	assert b.link === null && b.retry === null && b.state == LinkState.Offline;
	await closeAll(t);
}

test "a host that refuses the window shows refused, is not dialed again, and leaves local panes working" {
	const t = await twoHosts();
	const v = t.v;
	const path = freshPath();
	const refusing = listenUnix(path, {
		accepted: (c: Connection): void => {
			c.start(
				(chunk: uint8[]): void => {
					const no = encode({
						kind: MessageKind.Refused,
						reason: "this peer is not allowed",
					});
					if (no.ok) {
						const _sent = c.send(no.value);
					}
					c.finish();
				},
				(reason: CloseReason): void => {},
			);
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
	assert await until(
		(): boolean =>
			t.local.panes.length == 3 && v.primary().panes.running.length == 3,
	);
	if (refusing.ok) { refusing.value.close(); }
	cleanUp(path);
	await closeAll(t);
}

test "a host that keeps no session opens its new tab as a local pane, scoped apart from the local server's pane 1" {
	const t = await twoHosts();
	const v = t.v;
	const plain = v.addRemote(
		"plain",
		async (uploading: () => void): Promise<Result<Connection, DialError>> => {
			return Result.err({
				failure: Failure.Unkept,
				why: "no Haro server for this system",
				command: "printf 'plain-%s\\n' shell; exec sh",
			});
		},
	);
	v.retryNow(plain);
	assert await until((): boolean => plain.state == LinkState.Unkept);
	assert v.sidebarHosts()[2].state == "no session keeping";
	v.newTabOn(plain.id);
	assert await until(
		(): boolean =>
			plain.panes.running.length == 1 && v.shownHost() === plain,
	);
	assert await showsAt(v, at(plain, 1), "plain-shell");
	assert !(await screenAt(v, at(v.primary(), 1))).includes("plain-shell");
	await closeAll(t);
}

test "a host removed while its dial is still attaching has the new link detached, not attached" {
	const t = await twoHosts();
	const v = t.v;
	const path = freshPath();
	const slow = fakeWithTwoPanes(path);
	let released = false;
	const inner = dialUnix(path);
	const gone = v.addRemote(
		"gone",
		async (uploading: () => void): Promise<Result<Connection, DialError>> => {
			while (!released) { await sleepAsync(2); }
			return await inner(uploading);
		},
	);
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
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	const old = t.remote.latest;
	assert old !== null;
	if (old !== null) { t.remote.send(old, { kind: MessageKind.Bye }); }
	assert await until((): boolean => t.remote.byes == 1);
	await closeAll(t);
}

function hostLabelled(v: WorkspaceView, label: string): LinkedHost | null {
	return v.hosts.find((h: LinkedHost): boolean => h.label == label) ?? null;
}

test "choosing another machine's session in the sidebar draws that machine's panes" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	v.selectTab({ host: b.id, tab: b.w.tabs[0].id });
	v.windowAction(Action.SplitRight);
	assert await until((): boolean => v.layout().panes.length == 3);
	v.run({
		kind: AppCommandKind.SelectSession,
		session: { host: v.primary().id, session: v.primary().w.sessions[0].id },
	});
	assert v.shownHost().id == v.primary().id;
	assert await until((): boolean => v.layout().panes.length == 2);
	assert t.notes.fatal == "";
	await closeAll(t);
}

test "two servers' tabs list grouped by host, typing reaches its own server, and equal pane ids stay apart" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	const hosts = v.sidebarHosts();
	assert hosts.length == 2;
	assert hosts[0].label == "local" &&
		hosts[0].header &&
		hosts[0].tabs.length == 1;
	assert hosts[1].label == "build" &&
		hosts[1].state == "" &&
		hosts[1].tabs.length == 1;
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
	assert await until(
		(): boolean => t.remote.panes.length == 3 && b.panes.running.length == 3,
	);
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
	v.run({
		kind: AppCommandKind.SelectTab,
		tab: { host: v.primary().id, tab: v.primary().w.tabs[0].id },
	});
	assert v.shownHost().id == v.primary().id;
	assert t.notes.fatal == "";
	await closeAll(t);
}

test "host dialog commands keep a rejected submission open and close a saved one" {
	const notes = new Notes();
	notes.book = freshPath() + ".hosts";
	const v = openView(notes);
	try {
		const h = v.surface();
		v.run({ kind: AppCommandKind.AddHost });
		flush();
		assert h.hostDialog().ask == HostAsk.Add;
		h.run({ kind: AppCommandKind.EditHostLabel, label: "draft" });
		h.run({ kind: AppCommandKind.EditHostAddress, address: "user@draft" });
		flush();
		assert h.hostDialog().label == "draft" &&
			h.hostDialog().address == "user@draft";
		h.run({ kind: AppCommandKind.StepHostChoice, by: 1 });
		assert h.hostDialog().picked == 0;
		v.run({ kind: AppCommandKind.SubmitHost, label: "", address: "build" });
		flush();
		assert v.hostDialog.ask() == HostAsk.Add;
		assert v.hostDialog.error() == "A host needs a label.";
		v.run({
			kind: AppCommandKind.SubmitHost,
			label: "build",
			address: freshPath(),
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

	const first = await attachedView(notes, localPath);
	assert first.addHost("build", remotePath).ok;
	const kept = readKept(notes.book);
	assert kept.ok &&
		kept.value.length == 1 &&
		kept.value[0].address == remotePath;
	await first.quit();

	const again = await attachedView(notes, localPath);
	again.addHosts([]);
	const back = hostLabelled(again, "build");
	assert back !== null;
	if (back === null) { return; }
	again.retryNow(back);
	assert await until(
		(): boolean =>
			back.state == LinkState.Connected && back.panes.running.length == 2,
	);
	assert await showsAt(again, at(back, 1), "kept-marker");
	await again.quit();

	const configured = await attachedView(notes, localPath);
	configured.addHosts([{ label: "build", address: "other" }]);
	assert configured.hosts.filter((h: LinkedHost): boolean => h.label == "build")
		.length == 1;
	assert configured.kept.length == 0;
	await configured.quit();

	const last = await attachedView(notes, localPath);
	last.addHosts([]);
	const gone = hostLabelled(last, "build");
	assert gone !== null;
	if (gone !== null) { await last.removeHost(gone.id); }
	assert hostLabelled(last, "build") === null;
	const left = readKept(notes.book);
	assert left.ok && left.value.length == 0;
	await last.quit();
	const after = await attachedView(notes, localPath);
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
	const v = openView(notes);
	try {
		v.connect();
		const local = v.primary();
		v.newTabOn(local.id);
		assert await until((): boolean => local.panes.running.length == 1);
		const far = v.addRemote("far", dialUnix(remotePath));
		v.retryNow(far);
		assert await until(
			(): boolean => far.state == LinkState.Connected && far.w.tabs.length > 0,
		);
		v.sendTo(local, {
			kind: CommandKind.ClosePane,
			pane: local.panes.running[0].id,
		});
		assert await until((): boolean => local.w.tabs.length == 0);
		assert local.state == LinkState.InProcess, local.state.toString();
		v.newTabOn(local.id);
		assert await until(
			(): boolean =>
				local.panes.running.length == 1 && v.shownHost().id == local.id,
		);
		flush();
		const s = v.surface();
		const at = { host: local.id, tab: local.w.tabs[0].id };
		s.run({ kind: AppCommandKind.SetTabTitle, tab: at, title: "again" });
		assert await until((): boolean => local.w.tabs[0].title == "again");
	} finally {
		await v.quit();
		remote.close();
		cleanUp(remotePath);
	}
}
