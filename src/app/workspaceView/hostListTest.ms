import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { flush } from "../../../../neon/src/core/runtime";
import { dialUnix } from "../../client/connect";
import { readKept } from "../../client/hostBook";
import { AppCommandKind } from "../../command/command";
import { Action } from "../../input/bindings";
import { writeText } from "../../vt/vt";
import { PaneId } from "../../workspace/tree";
import { CommandKind } from "../../workspace/workspace";
import { HostAsk } from "../components/features/hosts/hostDialogModel";
import { run, windowAction } from "./commands";
import { retryNow } from "./hostLink";
import { addHost, addHosts, addRemote, removeHost } from "./hostList";
import { connect } from "./lifecycle";
import { LinkState, LinkedHost } from "./linkedHost";
import { quit } from "./quit";
import { sendTo } from "./send";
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
	freshPath,
	openView,
	screenAt,
	seqOf,
	showsAt,
	twoHosts,
	until,
} from "./workspaceTestSupport";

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
