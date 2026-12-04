import { Setter, accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { render } from "../../../../../../neon/src/render/host";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { View } from "../../../../../../neon/src/components/primitives";
import { VoidHost, createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
import { Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../../void/src/void2d/types";
import { DEFAULT_FONT, FontStyle, registerFace } from "../../../../../../void/src/void2d/font";
import { Axis, DividerCells, PaneId } from "../../../../workspace/tree";
import {
	CommandKind,
	Workspace,
	WorkspaceCommand,
	activeTab,
	apply,
	create,
} from "../../../../workspace/workspace";
import {
	AppCommand, AppCommandKind, CellMetrics, FrameView, HostId, HostPane, SidebarHost,
	SidebarPane, SidebarTab,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import { DividerStyle, FrameLayout, frameLayoutView, frameOf } from "./frameLayout";
import { DEFAULT_FRAME_LOOK, FrameLook, PaneFrame } from "./paneFrame";

const COLS: int32 = 81;
const ROWS: int32 = 25;
const CELL: float64 = 10;
const ROW: float64 = 20;
const FAMILY = "Frame Test Mono";

interface Rig {
	vh: VoidHost;
	w: Workspace;
	setLayout: Setter<FrameLayout>;
	setHost: Setter<HostId>;
	log: string[];
	built: HostPane[];
}

function must(w: Workspace, c: WorkspaceCommand): void {
	const result = w.apply(c, COLS, ROWS);
	if (!result.ok) { throw new Error(`refused: ${result.error.toString()}`); }
}

function laidOut(w: Workspace): FrameLayout {
	const tab = w.activeTab();
	if (tab === null) { throw new Error("no tab"); }
	return frameOf(tab, COLS, ROWS, w.dividerCells, (id: PaneId): string => "");
}

function run(r: Rig, c: WorkspaceCommand): void {
	must(r.w, c);
	r.setLayout(laidOut(r.w));
}

function settle(r: Rig, c: WorkspaceCommand): void {
	run(r, c);
	flush();
	laidOutView(r.vh);
}

function laidOutView(vh: VoidHost): void {
	vh.layout((COLS as float64) * CELL as float32, (ROWS as float64) * ROW as float32);
}

function rigWith(
	divider: DividerCells,
	look: FrameLook,
	deferLayout: boolean = false,
	axis: Axis = Axis.SideBySide,
	hosts: SidebarHost[] = [],
	remainderAtLeft: boolean = false,
	header?: (at: HostPane, stock: () => NeonNode) => NeonNode,
): Rig {
	const created = Workspace.create(divider);
	if (!created.ok) { throw new Error("divider refused"); }
	const w = created.value;
	must(w, { kind: CommandKind.NewTab });
	must(w, { kind: CommandKind.Split, pane: 1 as PaneId, axis: axis, before: false });
	const [layout, setLayout] = createSignal<FrameLayout>(laidOut(w));
	const [host, setHost] = createSignal<HostId>(7 as HostId);
	registerFace("assets/JetBrainsMonoNL-Regular.ttf", FAMILY, 400, FontStyle.Normal);
	registerChromeFont();
	const metrics: CellMetrics = {
		fontSize: accessor((): number => 14),
		fontFamily: accessor((): string => FAMILY),
		cellWidth: accessor((): number => CELL),
		rowHeight: accessor((): number => ROW),
	};
	const vh = createVoidHostWith(
		Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)),
		DEFAULT_FONT,
	);
	const r: Rig = { vh: vh, w: w, setLayout: setLayout, setHost: setHost, log: [], built: [] };
	const h = mockSurface();
	h.metrics = metrics;
	h.hosts = accessor((): SidebarHost[] => hosts);
	h.frame = accessor((): FrameView => ({
		host: host(), layout: layout().frameLayoutView(), look: look, inset: 0,
	}));
	h.run = (c: AppCommand): void => {
		match (c.kind) {
			AppCommandKind.FocusPane => {
				if (c.pane.host != host()) { throw new Error("focus command lost its host"); }
				r.log.push(`focus ${c.pane.pane as int32}`);
				run(r, { kind: CommandKind.FocusPane, pane: c.pane.pane });
			},
			AppCommandKind.MoveDivider => {
				if (c.host != host()) { throw new Error("divider command lost its host"); }
				r.log.push(`move ${c.pane as int32} ${c.by}`);
				const move: WorkspaceCommand = { kind: CommandKind.MoveDivider, pane: c.pane, axis: c.axis, by: c.by };
				if (deferLayout) { must(w, move); } else { run(r, move); }
			},
			_ => { throw new Error(`unexpected frame command ${c.kind.toString()}`); },
		}
	};
	render(element(<PaneFrame haro={h} remainderAtLeft={(): boolean => remainderAtLeft}
		header={header} pane={(at: HostPane): NeonNode => {
		r.built.push(at);
		return <View style={{ flexGrow: 1 }} />;
	}} />), vh.host, vh.root);
	laidOutView(vh);
	return r;
}

function rig(): Rig {
	return rigWith({ cols: 1, rows: 1 }, DEFAULT_FRAME_LOOK);
}

test "a press inside an unfocused pane focuses it" {
	const r = rig();
	r.vh.pointerDown(100.0, 100.0, 1);
	flush();
	r.vh.pointerUp(100.0, 100.0, 1);
	flush();
	assert r.log.join("|") == "focus 1", r.log.join("|");
	r.vh.pointerDown(100.0, 100.0, 1);
	flush();
	r.vh.pointerUp(100.0, 100.0, 1);
	flush();
	assert r.log.join("|") == "focus 1", r.log.join("|");
}

function longPathHost(): SidebarHost {
	const pane: SidebarPane = { id: 1, title: "Claude Code", cwd: "/home/dev/projects/haro/src/app/components/features",
		branch: "", focused: true, badge: "", argv: [] };
	const tab: SidebarTab = { id: 1, session: 1, title: "1", active: true, attention: false, panes: [pane] };
	return {
		id: 7, label: "remote", state: "", latency: "", reason: "", header: true, shown: true,
		live: true, sessions: [], agents: [], metadataError: "", tabs: [tab], home: "/home/dev",
	};
}

test "a pane header narrowed cell by cell keeps placing its ellipsized title" {
	const r = rigWith({ cols: 1, rows: 1 }, DEFAULT_FRAME_LOOK, false, Axis.SideBySide,
		[longPathHost()]);
	r.vh.pointerDown(405.0, 100.0, 1);
	flush();
	for (let x = 395; x >= 5; x -= 10) {
		r.vh.pointerMove(x as float32, 100.0, 1, true);
		flush();
		laidOutView(r.vh);
	}
	for (let x = 15; x <= 405; x += 10) {
		r.vh.pointerMove(x as float32, 100.0, 1, true);
		flush();
		laidOutView(r.vh);
	}
	r.vh.pointerUp(405.0, 100.0, 1);
	flush();
	assert r.log.length > 40, r.log.join("|");
	assert laidOut(r.w).lines[0].at == 40, `${laidOut(r.w).lines[0].at}`;
}

test "a partial column goes to the sidebar side, a partial row below the tabs" {
	for (const left of [false, true]) {
		const r = rigWith({ cols: 1, rows: 1 }, DEFAULT_FRAME_LOOK, false,
			Axis.SideBySide, [], left);
		r.vh.layout(817.0, 517.0);
		const x: float32 = left ? 415 : 401;
		r.vh.pointerDown(x, 100.0, 1);
		r.vh.pointerMove(x + 10, 100.0, 1, true);
		r.vh.pointerUp(x + 10, 100.0, 1);
		flush();
		assert r.log.join("|") == "move 1 1", r.log.join("|");
	}
	const r = rigWith({ cols: 1, rows: 2 }, DEFAULT_FRAME_LOOK, false,
		Axis.Stacked);
	r.vh.layout(817.0, 517.0);
	const y = (laidOut(r.w).lines[0].at * ROW + 17 + CELL / 2) as float32;
	r.vh.pointerDown(100.0, y, 1);
	r.vh.pointerMove(100.0, y + 20, 1, true);
	r.vh.pointerUp(100.0, y + 20, 1);
	flush();
	assert r.log.join("|") == "move 1 1", r.log.join("|");
}

test "dragging the divider resizes cell by cell from where the model left it" {
	const r = rig();
	r.vh.pointerDown(405.0, 100.0, 1);
	flush();
	r.vh.pointerMove(408.0, 100.0, 1, true);
	flush();
	assert r.log.length == 0;
	r.vh.pointerMove(431.0, 100.0, 1, true);
	flush();
	assert r.log.join("|") == "move 1 3", r.log.join("|");
	assert laidOut(r.w).lines[0].at == 43;
	r.vh.pointerMove(395.0, 100.0, 1, true);
	flush();
	assert r.log.join("|") == "move 1 3|move 1 -4", r.log.join("|");
	r.vh.pointerMove(5.0, 100.0, 1, true);
	flush();
	assert r.log[2] == "move 1 -39";
	assert laidOut(r.w).lines[0].at == 1;
	r.vh.pointerMove(15.0, 100.0, 1, true);
	flush();
	assert r.log.length == 3;
	r.vh.pointerMove(395.0, 100.0, 1, true);
	flush();
	assert r.log[3] == "move 1 38";
	r.vh.pointerUp(395.0, 100.0, 1);
	flush();
	r.vh.pointerMove(500.0, 100.0, 0, false);
	flush();
	assert r.log.length == 4;
	assert laidOut(r.w).lines[0].at == 39;
}

test "a drag observes applied moves while the next layout is still deferred" {
	const r = rigWith({ cols: 1, rows: 1 }, DEFAULT_FRAME_LOOK, true);
	r.vh.pointerDown(405.0, 100.0, 1);
	flush();
	r.vh.pointerMove(431.0, 100.0, 1, true);
	flush();
	assert r.log.join("|") == "move 1 3", r.log.join("|");
	r.vh.pointerMove(431.0, 100.0, 1, true);
	flush();
	assert r.log.length == 1, r.log.join("|");
	r.vh.pointerMove(395.0, 100.0, 1, true);
	flush();
	assert r.log.join("|") == "move 1 3|move 1 -4", r.log.join("|");
	assert laidOut(r.w).lines[0].at == 39;
	r.vh.pointerUp(395.0, 100.0, 1);
	flush();
}

test "dragging a divider away from the focused pane moves it and keeps the focus" {
	const r = rig();
	settle(r, { kind: CommandKind.FocusPane, pane: 1 as PaneId });
	settle(r, { kind: CommandKind.Split, pane: 1 as PaneId, axis: Axis.Stacked, before: false });
	settle(r, { kind: CommandKind.FocusPane, pane: 2 as PaneId });
	r.vh.pointerDown(100.0, 243.0, 1);
	flush();
	r.vh.pointerMove(100.0, 283.0, 1, true);
	flush();
	r.vh.pointerUp(100.0, 283.0, 1);
	flush();
	assert r.log.join("|") == "move 1 2", r.log.join("|");
	assert laidOut(r.w).focused == (2 as PaneId);
}

test "three laid-out pane borders leave the same gap in both directions" {
	const r = rigWith({ cols: 1, rows: 2 }, DEFAULT_FRAME_LOOK);
	settle(r, { kind: CommandKind.Split, pane: 2 as PaneId,
		axis: Axis.Stacked, before: false });
	r.vh.layout(817.0, 517.0, 2.0);
	const borders = r.vh.tree.nodes.flatMap((n) =>
		n !== null && n.style?.borderWidth == 1 ? [r.vh.describe(n)] : []);
	assert borders.length == 3;
	borders.sort((a, b) => a.x == b.x ? a.y - b.y : a.x - b.x);
	const [left, top, bottom] = borders;
	const across = top.x - (left.x + left.w);
	const down = bottom.y - (top.y + top.h);
	assert across == CELL && down == across,
		`edge gaps: side-by-side ${across}, stacked ${down}`;
}

test "the middle divider of four columns can be dragged" {
	const r = rig();
	settle(r, { kind: CommandKind.FocusPane, pane: 1 as PaneId });
	settle(r, { kind: CommandKind.Split, pane: 1 as PaneId, axis: Axis.SideBySide, before: false });
	settle(r, { kind: CommandKind.FocusPane, pane: 2 as PaneId });
	settle(r, { kind: CommandKind.Split, pane: 2 as PaneId, axis: Axis.SideBySide, before: false });
	r.vh.pointerDown(405.0, 100.0, 1);
	flush();
	r.vh.pointerMove(431.0, 100.0, 1, true);
	flush();
	r.vh.pointerUp(431.0, 100.0, 1);
	flush();
	assert r.log.join("|") == "move 3 3", r.log.join("|");
	assert laidOut(r.w).focused == (4 as PaneId);
}

test "changing host during a drag cancels it and rebuilds pane content with qualified identities" {
	const r = rig();
	assert r.built.length == 2 && r.built[0].host == (7 as HostId);
	r.vh.pointerDown(405.0, 100.0, 1);
	flush();
	r.setHost(9 as HostId);
	flush();
	laidOutView(r.vh);
	assert r.built.length == 4;
	assert r.built[2].host == (9 as HostId) && r.built[3].host == (9 as HostId);
	r.vh.pointerMove(431.0, 100.0, 1, true);
	flush();
	assert r.log.length == 0;
	r.vh.pointerUp(431.0, 100.0, 1);
	flush();
	r.vh.pointerDown(100.0, 100.0, 1);
	flush();
	assert r.log.join("|") == "focus 1";
}

test "under pane headers a stacked divider is grabbed in the gap between cards and moves by whole rows" {
	const r = rigWith({ cols: 1, rows: 2 }, DEFAULT_FRAME_LOOK, false, Axis.Stacked);
	const at = laidOut(r.w).lines[0].at;
	const header = ((at + 1) as float64) * ROW + 5.0;
	r.vh.pointerDown(100.0, header as float32, 1);
	flush();
	r.vh.pointerMove(100.0, (header + ROW) as float32, 1, true);
	flush();
	r.vh.pointerUp(100.0, (header + ROW) as float32, 1);
	flush();
	assert !r.log.some((line: string): boolean => line.startsWith("move")), r.log.join("|");
	r.log = [];
	const lower = (at as float64) * ROW + 3.0;
	r.vh.pointerDown(100.0, lower as float32, 1);
	flush();
	r.vh.pointerMove(100.0, (lower + 8.0) as float32, 1, true);
	flush();
	assert r.log.length == 0, r.log.join("|");
	r.vh.pointerMove(100.0, (lower + ROW) as float32, 1, true);
	flush();
	assert r.log.join("|") == "move 1 1", r.log.join("|");
	assert laidOut(r.w).lines[0].at == at + 1;
}

test "a thin line without divider cells is grabbed around it and snaps to cell boundaries" {
	const r = rigWith({ cols: 0, rows: 0 }, { ...DEFAULT_FRAME_LOOK, style: DividerStyle.Line });
	assert laidOut(r.w).lines[0].at == 41;
	r.vh.pointerDown(412.0, 100.0, 1);
	flush();
	r.vh.pointerMove(436.0, 100.0, 1, true);
	flush();
	r.vh.pointerUp(436.0, 100.0, 1);
	flush();
	assert r.log.join("|") == "move 1 3", r.log.join("|");
	assert laidOut(r.w).lines[0].at == 44;
}

test "stock PaneHeader renders title when no header callback is given" {
	const r = rigWith({ cols: 1, rows: 1 }, DEFAULT_FRAME_LOOK, false, Axis.SideBySide,
		[longPathHost()]);
	flush();
	laidOutView(r.vh);
	assert r.built.length == 2, `expected 2 body calls: ${r.built.length}`;
	const texts = r.vh.tree.nodes.flatMap((n) =>
		n !== null ? [r.vh.describe(n).text] : []).filter((t) => t != "");
	assert texts.some((t: string): boolean => t.includes("Claude Code")),
		`expected "Claude Code" in text nodes: ${texts.join("|")}`;
}

test "header callback can delegate to stock PaneHeader" {
	const r = rigWith({ cols: 1, rows: 1 }, DEFAULT_FRAME_LOOK, false, Axis.SideBySide,
		[longPathHost()], false,
		(at: HostPane, stock: () => NeonNode): NeonNode => stock());
	flush();
	laidOutView(r.vh);
	assert r.built.length == 2, `expected 2 body calls: ${r.built.length}`;
	const texts = r.vh.tree.nodes.flatMap((n) =>
		n !== null ? [r.vh.describe(n).text] : []).filter((t) => t != "");
	assert texts.some((t: string): boolean => t.includes("Claude Code")),
		`expected "Claude Code" via stock() in text nodes: ${texts.join("|")}`;
}
