import { ViewHandle } from "../../../../neon/src/components/primitives";
import { createEffect } from "../../../../neon/src/core/effect";
import { flush } from "../../../../neon/src/core/runtime";
import { NeonEvent, neonEvent } from "../../../../neon/src/render/event";
import { HostNode, mockHost, mockNode } from "../../../../neon/src/render/host";
import { dialUnix } from "../../client/connect";
import { attachFrom } from "../../client/link";
import { Cleanup } from "../../../../neon/src/core/types";
import { TitleButtons } from "../../surface/surface";
import { AppCommandKind } from "../../command/command";
import { Config, defaults } from "../../config/config";
import { parse } from "../../config/parse";
import { Action, KeyEntry } from "../../input/bindings";
import { Step, Unit } from "../../select/select";
import { OLDEST_PROTOCOL } from "../../server/protocol";
import { connectToUnix } from "../../server/transport";
import {
	PaneScroll,
	SidebarAgent,
	SidebarHost,
	SidebarTab,
} from "../../surface/sidebar";
import { vtBuild } from "../../vt/snapshot";
import { HaroLayout, tweakedLayout } from "../../surface/viewLayout";
import { ProgramNeed, ProgramState } from "../../vt/programStatus";
import { HostId, HostPane } from "../../workspace/hosted";
import { PaneContext, empty } from "../../workspace/paneContext";
import { Axis, Pane, PaneId, TabId, panes } from "../../workspace/tree";
import { keyed } from "../components/features/terminal/paneEvents";
import { CommandKind } from "../../workspace/workspace";
import { Closing, ask } from "../components/features/confirm/confirmModel";
import { ConfigOutcome } from "../components/features/terminal/paneModel";
import { registerChromeFont } from "../components/ui/chromeText";
import { RunningPane, paneOf } from "../panes";
import { CHROME_FONT_FAMILY } from "../theme";
import { askClosePane } from "./closing";
import { run, viewCommand, windowAction } from "./commands";
import { attachTo, detachPanes } from "./hostLink";
import { connect, open, openChecked } from "./lifecycle";
import { show } from "../components/features/workspace/paneMenuModel";
import { dismissPaneMenu, swapPane } from "./paneCommands";
import { redraw } from "./redraw";
import { sidebarHosts } from "./sidebarHosts";
import { LinkState } from "./linkedHost";
import { quit } from "./quit";
import { surface } from "./surface";
import { WorkspaceView, focusedModel, primary, shownHost } from "./view";
import {
	Notes,
	attachedView,
	cleanUp,
	closeAll,
	fakeWithTwoPanes,
	focusedIs,
	freshPath,
	openView,
	runningIds,
	seqOf,
	settled,
	shows,
	testHost,
	treeIds,
	twoHosts,
	until,
} from "./workspaceTestSupport";

test "window close and config commands share the public dispatcher and keep close confirmation" {
	const notes = new Notes();
	const v = openView(notes);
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
	const v = openView(notes);
	const root: HaroLayout = {
		kind: "row",
		children: [
			{ kind: "block", id: "side", view: "sessions", px: 268 },
			{
				kind: "stack",
				id: "panel",
				hidden: true,
				active: "files",
				children: [
					{ kind: "block", id: "files", view: "agents" },
					{ kind: "block", id: "inbox", view: "status" },
				],
			},
		],
	};
	v.app = { ...v.app, layoutRoot: (): HaroLayout | null => root };
	const h = v.surface();
	h.run({ kind: AppCommandKind.ToggleLayoutNode, id: "panel" });
	h.run({
		kind: AppCommandKind.SelectLayoutChild,
		stack: "panel",
		child: "inbox",
	});
	h.run({
		kind: AppCommandKind.ResizeLayoutNode,
		id: "side",
		px: null,
		weight: 2,
	});
	const shown = tweakedLayout(root, v.layoutTweaks.all());
	const panel = shown.children![1];
	assert panel.hidden == false && panel.active == "inbox",
		JSON.stringify(panel);
	assert shown.children![0].weight == 2 && shown.children![0].px === null;
	assert (v.store.get("layout.tweaks") ?? "").includes("inbox");
	h.run({ kind: AppCommandKind.ShowLayoutNode, id: "panel", shown: false });
	assert tweakedLayout(root, v.layoutTweaks.all()).children![1].hidden == true;
	h.run({ kind: AppCommandKind.ToggleLayoutNode, id: "nowhere" });
	assert notes.lines.some(
		(line: string): boolean =>
			line.includes("layout.toggle") && line.includes("'nowhere'"),
	),
		notes.lines.join("\n");
}

test "the stock link opener opens a web link and refuses a link to a program" {
	const host = testHost(new Notes());
	const opened: string[] = [];
	host.openLink = (uri: string): void => {
		opened.push(uri);
	};
	openChecked(host, "https://example.com/a");
	openChecked(host, "file:///c:/x.exe");
	assert opened.join(",") == "https://example.com/a", opened.join(",");
}

test "closing a server pane asks first only when the server says its shell runs a program" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	fake.busyPanes = [2 as PaneId];
	const notes = new Notes();
	const v = await attachedView(notes, path);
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

test "Tab rename targets its owner and empty names restore numeric labels" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const _created = fake.apply({ kind: CommandKind.NewTab });
	assert fake.w.tabs.length == 2;
	const v = await attachedView(new Notes(), path);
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
		h.run({
			kind: AppCommandKind.SelectTab,
			tab: { host: at.host, tab: fake.w.tabs[1].id },
		});
		h.run({ kind: AppCommandKind.SetTabTitle, tab: at, title: "Compile" });
		assert await until((): boolean => h.hosts()[0].tabs[0].title == "Compile");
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
		h.run({
			kind: AppCommandKind.SetTabTitle,
			tab: { host: 999 as HostId, tab: at.tab },
			title: "foreign",
		});
		assert fake.w.tabs[0].title === null;
	} finally {
		await v.quit();
		fake.close();
		cleanUp(path);
	}
}

test "the surface reads live queries and runs the same window dispatch" {
	const v = openView(new Notes());
	try {
		const tab: SidebarTab = {
			id: 1,
			session: 1,
			title: "shell",
			active: true,
			attention: false,
			panes: [
				{
					id: 1,
					title: "shell",
					cwd: "~",
					branch: "",
					focused: true,
					badge: "",
					argv: [],
				},
			],
		};
		v.setTabs([
			{
				id: 0,
				label: "local",
				state: "",
				latency: "",
				reason: "",
				header: true,
				shown: true,
				live: true,
				tabs: [tab],
				sessions: [
					{
						id: 1,
						name: "Session 1",
						named: true,
						cwd: "",
						detail: "",
						upstream: "",
						ahead: 0,
						behind: 0,
						syncing: false,
						active: true,
						tabs: [tab],
					},
				],
				agents: [],
				metadataError: "",
			},
		]);
		flush();
		assert v.sidebar.shown();
		let hidden = defaults();
		hidden.sidebarVisible = false;
		v.setConfig(hidden);
		flush();
		assert !v.sidebar.shown();
		v.setConfig(defaults());
		flush();
		assert v.sidebar.shown();
		const h = v.surface();
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 31 });
		let accented = defaults();
		accented.focusedDividerColor = { r: 0x12, g: 0x34, b: 0x56 };
		v.setConfig(accented);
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
		const shown = v.sidebar.shown();
		h.run({ kind: AppCommandKind.ToggleSidebar });
		flush();
		assert v.sidebar.shown() != shown;
		v.run({ kind: AppCommandKind.ConfirmClose });
		assert !v.quitting;
		v.confirm.ask({ what: Closing.Pane, program: "vim", count: 1 }, 8, 800);
		v.run({ kind: AppCommandKind.CancelClose });
		assert !v.confirm.visible() && !v.quitting;
	} finally {
		await v.quit();
	}
}

test "a view's keys and resume follow a reload that changes only them" {
	const notes = new Notes();
	const v = openView(notes);
	try {
		v.connect();
		const h = v.surface();
		const zooms = (): int32 =>
			h.keys().filter((k: KeyEntry): boolean => k.action == "toggle_pane_zoom")
				.length as int32;
		const before = zooms();
		let seen: string[] = [];
		createEffect(
			(): string => `${zooms()} ${h.resume().on}`,
			(now: string, was: string | null): Cleanup | null => {
				seen.push(now);
				return null;
			},
		);
		flush();
		const changed =
			parse(`{"keybinds":[{"keys":"ctrl+k","action":"toggle_pane_zoom"}],
"agentResume":false}`);
		assert changed.ok, changed.ok ? "" : changed.error;
		registerChromeFont();
		notes.configured({
			outcome: ConfigOutcome.Loaded,
			config: changed.value,
			family: CHROME_FONT_FAMILY,
			error: "",
		});
		flush();
		assert seen.join(",") == `${before} true,${before + 1} false`,
			seen.join(",");
	} finally {
		await v.quit();
	}
}

test "the Dock badge counts agents that need the person and clears when none do" {
	const notes = new Notes();
	const v = openView(notes);
	try {
		v.connect();
		const agent = (pane: int32, state: ProgramState): SidebarAgent => ({
			id: "",
			pane: pane,
			session: 1,
			sessionName: "Work",
			repo: "",
			title: "",
			app: "Pi",
			state: state,
			need: ProgramNeed.None,
			progress: -1,
			message: "",
			focused: false,
		});
		const machine = (agents: SidebarAgent[]): SidebarHost => ({
			id: 0,
			label: "local",
			state: "",
			latency: "",
			reason: "",
			header: true,
			shown: true,
			live: true,
			tabs: [],
			sessions: [],
			agents: agents,
			metadataError: "",
		});
		v.setTabs([
			machine([
				agent(1, ProgramState.Blocked),
				agent(2, ProgramState.Done),
				agent(3, ProgramState.Working),
				agent(4, ProgramState.Idle),
				agent(5, ProgramState.Error),
			]),
		]);
		flush();
		v.setTabs([
			machine([
				agent(1, ProgramState.Blocked),
				agent(2, ProgramState.Idle),
				agent(3, ProgramState.Working),
				agent(4, ProgramState.Idle),
				agent(5, ProgramState.Error),
			]),
		]);
		flush();
		v.setTabs([machine([agent(3, ProgramState.Working)])]);
		flush();
		assert notes.badges.join(",") == "3,2,0", notes.badges.join(",");
	} finally {
		await v.quit();
	}
}

test "the surface reads the title strip from the window and a drag reaches the host" {
	const notes = new Notes();
	notes.strip = {
		height: 32, leading: 69, buttons: TitleButtons.None,
	};
	const v = openView(notes);
	try {
		const h = v.surface();
		assert h.titleBar().height == 32 && h.titleBar().leading == 69;
		h.run({ kind: AppCommandKind.StartWindowDrag });
		assert notes.drags == 1;
		h.run({ kind: AppCommandKind.TitleBarDoubleClick });
		assert notes.zooms == 1 && notes.drags == 1;
		h.run({ kind: AppCommandKind.MinimizeWindow });
		h.run({ kind: AppCommandKind.ToggleMaximizeWindow });
		assert notes.minimized == 1 && notes.maximized == 1;
		h.run({
			kind: AppCommandKind.PlaceMaximizeButton,
			x: 808, y: 0, width: 46, height: 32,
		});
		assert notes.maximizeAt == "808,0 46x32", notes.maximizeAt;
	} finally {
		await v.quit();
	}
}

test "a view command from the surface or a keybind reaches the views, and a refusal is noted" {
	const notes = new Notes();
	const v = openView(notes);
	try {
		v.surface().run({
			kind: AppCommandKind.ViewCommand,
			view: "sidebar",
			command: "refresh",
		});
		v.viewCommand("statusBar.toggle");
		assert notes.viewCommands.join(",") == "sidebar.refresh,statusBar.toggle",
			notes.viewCommands.join(",");
		notes.viewRefusal = "sidebar.refresh: views.ms gives no sidebar view";
		v.viewCommand("sidebar.refresh");
		assert notes.lines.includes(notes.viewRefusal), notes.lines.join("|");
	} finally {
		await v.quit();
	}
}

test "the agent finder opens on the focused agent, filters, steps around and closes" {
	const notes = new Notes();
	const v = openView(notes);
	try {
		v.connect();
		const h = v.surface();
		const agent = (
			pane: int32,
			title: string,
			focused: boolean,
		): SidebarAgent => ({
			id: "",
			pane: pane,
			session: 1,
			sessionName: "Work",
			repo: "",
			title: title,
			app: "Pi",
			state: ProgramState.Idle,
			need: ProgramNeed.None,
			progress: -1,
			message: "",
			focused: focused,
		});
		v.setTabs([
			{
				id: 0,
				label: "local",
				state: "",
				latency: "",
				reason: "",
				header: true,
				shown: true,
				live: true,
				tabs: [],
				sessions: [],
				metadataError: "",
				home: "",
				agents: [
					agent(1, "tests", false),
					agent(2, "docs", true),
					agent(3, "build", false),
				],
			},
		]);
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
	} finally {
		await v.quit();
	}
}

test "choosing an agent on another machine shows that machine, focuses the agent's pane and closes the finder" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	assert v.shownHost().id == v.primary().id;
	const tab = b.w.tabs[0];
	const other = b.panes.running.find(
		(r: RunningPane): boolean => r.id != tab.focused,
	);
	assert other !== null;
	if (other === null) { return; }
	v.run({ kind: AppCommandKind.FindAgent });
	flush();
	assert v.agentFinder.visible();
	v.run({
		kind: AppCommandKind.ChooseAgent,
		pane: { host: b.id, pane: other.id },
	});
	assert !v.agentFinder.visible();
	assert v.shownHost().id == b.id;
	assert await until((): boolean => v.layout().focused == other.id);
	assert t.notes.fatal == "";
	await closeAll(t);
}

function paneNavigationConfig(): Config {
	const config = parse(`{"keybinds":[
{"keys":"ctrl+h","action":"focus_pane_left"},
{"keys":"ctrl+l","action":"focus_pane_right"},
{"keys":"ctrl+j","action":"focus_pane_down"}]}`);
	if (!config.ok) { throw new Error(config.error); }
	return config.value;
}

function ctrlKey(code: string): NeonEvent {
	const e = neonEvent("keydown");
	e.code = code;
	e.mods = 2;
	return e;
}

async function viewDialledFrom(
	notes: Notes,
	path: string,
): Promise<WorkspaceView> {
	const first = await connectToUnix(path, 2000);
	if (!first.ok) { throw new Error(`no connection to ${path}`); }
	const got = await attachFrom(
		first.value,
		dialUnix(path),
		(): void => {},
		vtBuild(),
		80,
		24,
		5000,
	);
	if (!got.ok) { throw new Error(`attach: ${got.error.why}`); }
	const { link, attached } = got.value;
	const host = testHost(notes);
	const v = WorkspaceView.open({ host, config: defaults(), link, attached });
	v.connect();
	await v.attachTo(link, attached);
	return v;
}

test "on an older server a split left is refused with a notice, and a split right still opens a pane" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	fake.onlySpeaks = OLDEST_PROTOCOL;
	const notes = new Notes();
	const v = await viewDialledFrom(notes, path);
	const link = v.primary().link;
	assert link !== null;
	if (link === null) { return; }
	assert runningIds(v) == "1,2";
	v.windowAction(Action.SplitLeft);
	const said = v.focusedModel()?.notice.text ?? "";
	assert said.startsWith("No split left or up") &&
		said.includes(`protocol ${OLDEST_PROTOCOL}`),
		said;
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
	const v = await viewDialledFrom(notes, path);
	const link = v.primary().link;
	assert link !== null;
	if (link === null) { return; }
	assert await until((): boolean => focusedIs(v, 2));
	const one: HostPane = { host: v.primary().id, pane: 1 as PaneId };
	const order = (): string =>
		fake.w.tabs[0].root
			.panes()
			.map((p: Pane): string => `${p.id as int32}`)
			.join(",");
	v.run({
		kind: AppCommandKind.SplitPane,
		pane: one,
		axis: Axis.SideBySide,
		before: false,
	});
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

test "ctrl h and l move between side-by-side panes and wrap at the window's edge, and ctrl j with no pane below reaches the program" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path, paneNavigationConfig());
	assert await until((): boolean => focusedIs(v, 2));
	const two = v.primary().panes.paneOf(2 as PaneId)?.model ?? null;
	assert two !== null;
	if (two === null) { return; }
	two.keyed(ctrlKey("KeyL"));
	assert await settled(notes);
	assert await until((): boolean => focusedIs(v, 1)),
		"ctrl l at the right edge did not wrap to the left pane";
	assert seqOf(fake, 2) == 0;
	const one = v.primary().panes.paneOf(1 as PaneId)?.model ?? null;
	assert one !== null;
	if (one === null) { return; }
	one.keyed(ctrlKey("KeyH"));
	assert await settled(notes);
	assert await until((): boolean => focusedIs(v, 2)),
		"ctrl h at the left edge did not wrap to the right pane";
	assert seqOf(fake, 1) == 0;
	two.keyed(ctrlKey("KeyJ"));
	assert await until((): boolean => seqOf(fake, 2) == 1),
		`${seqOf(fake, 2)} inputs`;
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
	const v = await attachedView(notes, path);
	const scrollOf = (): PaneScroll | null =>
		v.sidebarHosts()[0].tabs[0].panes[0].scroll;
	assert await until((): boolean => scrollOf() !== null);
	const scroll = scrollOf();
	assert scroll !== null &&
		scroll.fromBottom == 0 &&
		scroll.len > 0 &&
		scroll.total >= scroll.len;
	assert v.sidebarHosts()[0].tabs[0].panes[0].selection === null;
	v.run({
		kind: AppCommandKind.PaneAction,
		pane: null,
		action: Action.SelectAll,
	});
	const selectedIn = (): int32 =>
		v
			.sidebarHosts()[0]
			.tabs[0].panes.filter((p): boolean => p.selection !== null)
			.length as int32;
	assert await until((): boolean => selectedIn() == 1),
		`${selectedIn()} panes selected`;
	v.run({
		kind: AppCommandKind.PaneAction,
		pane: { host: 0 as HostId, pane: 99 as PaneId },
		action: Action.SelectAll,
	});
	assert notes.lines.some((l): boolean => l.includes("SelectAll: no pane 99")),
		notes.lines.join("|");
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "send_text types into the named pane and swap_panes exchanges two panes' places" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path);
	const order = (): string =>
		v
			.sidebarHosts()[0]
			.tabs[0].panes.map((p): string => `${p.id}`)
			.join(",");
	assert order() == "1,2", order();
	const before = seqOf(fake, 2);
	v.run({
		kind: AppCommandKind.SendText,
		pane: { host: 0 as HostId, pane: 2 as PaneId },
		text: "echo hi\n",
	});
	assert await until((): boolean => seqOf(fake, 2) > before),
		`${seqOf(fake, 2)} inputs`;
	assert seqOf(fake, 1) == 0;
	v.run({
		kind: AppCommandKind.SendText,
		pane: { host: 0 as HostId, pane: 99 as PaneId },
		text: "x",
	});
	assert notes.lines.some((l): boolean => l.includes("send_text: no pane 99")),
		notes.lines.join("|");
	v.run({
		kind: AppCommandKind.SwapPanes,
		pane: { host: 0 as HostId, pane: 1 as PaneId },
		target: 2 as PaneId,
	});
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
	const v = await attachedView(notes, path);
	const shown = (i: int32): string => {
		const s = v.sidebarHosts()[0].tabs[0].panes[i].selection;
		return s === null
			? "none"
			: `${s.start.row}:${s.start.col}>${s.end.row}:${s.end.col}`;
	};
	const one = { host: 0 as HostId, pane: 1 as PaneId };
	v.run({
		kind: AppCommandKind.SelectAt,
		pane: one,
		row: 0,
		col: 4,
		unit: Unit.Cell,
	});
	assert await until((): boolean => shown(0) == "0:4>0:4"), shown(0);
	assert shown(1) == "none";
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Right });
	assert await until((): boolean => shown(0) == "0:4>0:5"), shown(0);
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Left });
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Left });
	v.run({ kind: AppCommandKind.AdjustSelection, pane: one, step: Step.Left });
	assert await until((): boolean => shown(0) == "0:4>0:2"), shown(0);
	v.run({
		kind: AppCommandKind.SelectAt,
		pane: one,
		row: 0,
		col: 1,
		unit: Unit.Word,
	});
	assert await until((): boolean => shown(0) == "0:0>0:9"), shown(0);
	v.run({ kind: AppCommandKind.ClearSelection, pane: one });
	assert await until((): boolean => shown(0) == "none"), shown(0);
	v.run({
		kind: AppCommandKind.AdjustSelection,
		pane: { host: 0 as HostId, pane: 2 as PaneId },
		step: Step.Up,
	});
	assert await until((): boolean =>
		notes.lines.some((l): boolean =>
			l.includes("pane 2: no selection to adjust"),
		),
	),
		notes.lines.join("|");
	v.run({
		kind: AppCommandKind.AdjustSelection,
		pane: { host: 0 as HostId, pane: 99 as PaneId },
		step: Step.Up,
	});
	assert notes.lines.some((l): boolean =>
		l.includes("adjust_selection: no pane 99"),
	),
		notes.lines.join("|");
	assert notes.fatal == "";
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "ctrl h reaches Neovim in a pane that runs it, and moves the focus again once it quits" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	fake.contexts = [
		{
			...PaneContext.empty(2 as PaneId),
			foreground: ["/opt/homebrew/bin/nvim", "notes.md"],
		},
	];
	const notes = new Notes();
	const v = await attachedView(notes, path, paneNavigationConfig());
	assert await until((): boolean => focusedIs(v, 2));
	const programs = v
		.sidebarHosts()[0]
		.tabs[0].panes.map((p): string => `${p.id}:${p.program}`)
		.join(",");
	assert programs == "1:,2:nvim", programs;
	const argv = v
		.sidebarHosts()[0]
		.tabs[0].panes.map((p): string => `${p.id}:${p.argv.join(" ")}`)
		.join(",");
	assert argv == "1:,2:/opt/homebrew/bin/nvim notes.md", argv;
	const two = v.primary().panes.paneOf(2 as PaneId)?.model ?? null;
	assert two !== null;
	if (two === null) { return; }
	two.keyed(ctrlKey("KeyH"));
	assert await settled(notes);
	assert await until((): boolean => seqOf(fake, 2) == 1),
		`${seqOf(fake, 2)} inputs`;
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

test "a pane menu keeps keyboard focus on redraw and swaps live panes by identity" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const v = await attachedView(new Notes(), path);
	try {
		const at: HostPane = { host: v.primary().id, pane: 1 as PaneId };
		const model = v.focusedModel()!;
		let takes = 0;
		const grid = mockHost();
		grid.focus = (n: HostNode, focused: boolean): void => {
			if (focused) { takes++; }
		};
		model.grid = new ViewHandle(
			grid,
			mockNode("view") as unknown as HostNode,
			(): boolean => true,
		);
		v.paneMenu.show({ at: at, active: 2 as PaneId, x: 50, y: 80 });
		flush();
		v.redraw();
		assert takes == 0 && v.paneMenu.visible();
		v.dismissPaneMenu();
		assert takes > 0;
		v.swapPane(at, 2 as PaneId);
		assert await until((): boolean => treeIds(v) == "2,1");
		assert takes > 0 && focusedIs(v, 2) && runningIds(v) == "1,2";
		assert await shows(v, 1, "one-marker") && await shows(v, 2, "two-marker");
	} finally {
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}
