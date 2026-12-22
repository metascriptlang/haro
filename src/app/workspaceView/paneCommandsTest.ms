import { ViewHandle } from "../../../../neon/src/components/primitives";
import { flush } from "../../../../neon/src/core/runtime";
import { NeonEvent, neonEvent } from "../../../../neon/src/render/event";
import { HostNode, mockHost, mockNode } from "../../../../neon/src/render/host";
import { dialUnix } from "../../client/connect";
import { attachFrom } from "../../client/link";
import { AppCommandKind } from "../../command/command";
import { Config, defaults } from "../../config/config";
import { parse } from "../../config/parse";
import { Action } from "../../input/bindings";
import { Step, Unit } from "../../select/select";
import { OLDEST_PROTOCOL } from "../../server/protocol";
import { connectToUnix } from "../../server/transport";
import { PaneScroll } from "../../surface/sidebar";
import { vtBuild } from "../../vt/snapshot";
import { HostId, HostPane } from "../../workspace/hosted";
import { PaneContext, empty } from "../../workspace/paneContext";
import { Axis, Pane, PaneId, panes } from "../../workspace/tree";
import { keyed } from "../components/features/terminal/paneEvents";
import { paneOf } from "../panes";
import { run, windowAction } from "./commands";
import { attachTo, detachPanes } from "./hostLink";
import { connect, open } from "./lifecycle";
import { show } from "../components/features/workspace/paneMenuModel";
import { dismissPaneMenu, swapPane } from "./paneCommands";
import { redraw } from "./redraw";
import { sidebarHosts } from "./sidebarHosts";
import { WorkspaceView, focusedModel, primary } from "./view";
import {
	Notes,
	attachedView,
	cleanUp,
	fakeWithTwoPanes,
	focusedIs,
	freshPath,
	runningIds,
	seqOf,
	settled,
	shows,
	testHost,
	treeIds,
	until,
} from "./workspaceTestSupport";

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
	const v = WorkspaceView.open(
		host,
		defaults(),
		"",
		null,
		null,
		null,
		link,
		attached,
	);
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
