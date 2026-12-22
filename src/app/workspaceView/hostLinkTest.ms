import { dialUnix } from "../../client/connect";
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
import { paneOf } from "../panes";
import { windowAction } from "./commands";
import { attachTo, detachPanes, retryNow } from "./hostLink";
import { addRemote, removeHost } from "./hostList";
import { LinkState } from "./linkedHost";
import { send, sendTo } from "./send";
import { sidebarHosts } from "./sidebarHosts";
import { newTabOn } from "./tabCommands";
import { paneAt, primary, shownHost } from "./view";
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
