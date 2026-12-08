import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, MockNode, fireEventWith, mockHost, mockNode, mockToString, render,
} from "../../../../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, Axis, FrameView, HostId, HostPane, PaneId, DEFAULT_FRAME_LOOK,
	ICON_CLOSE, ICON_SPLIT_DOWN, ICON_SPLIT_RIGHT, ICON_UNZOOM, ICON_ZOOM,
	ProgramNeed, ProgramState, SidebarHost, SidebarTab, paneHeaderRows,
} from "../../../../surface/surface";
import { eventNodes, mockSurface } from "../../../surfaceTestSupport";
import { PaneFrame } from "./paneFrame";
import { CommandKind, Workspace, activeTab, apply, create } from "../../../../workspace/workspace";
import { Box } from "../../../../surface/surface";
import { frameLayoutView, frameOf } from "./frameLayout";
import { cwd } from "std/process";
import { homeDir } from "std/os";
import { ensureDir, realpath, removeAll, writeFile } from "std/fs";
import { UserViews, ViewSources } from "../../../userViews";
import { paneHeaderAdapter } from "./paneHeaderSlot";

function borders(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.borderWidth == 1) { out.push(style); }
	for (const child of root.children) {
		for (const border of borders(child)) { out.push(border); }
	}
	return out;
}

function terminalBodies(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.position == "absolute" &&
		style.overflow == "hidden" && style.bottom == 0 &&
		style.borderRadius !== 10) {
		out.push(style);
	}
	for (const child of root.children) {
		for (const body of terminalBodies(child)) { out.push(body); }
	}
	return out;
}

function fills(root: MockNode): string[] {
	const out: string[] = [];
	const fill = root.style?.backgroundColor ?? null;
	if (fill !== null) { out.push(fill); }
	for (const child of root.children) {
		for (const below of fills(child)) { out.push(below); }
	}
	return out;
}

function roundedClips(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null && style.borderRadius == 10 &&
		style.overflow == "hidden") { out.push(style); }
	for (const child of root.children) {
		for (const clip of roundedClips(child)) { out.push(clip); }
	}
	return out;
}

test "rounded pane cards preserve terminal geometry and pane lifetime" {
	const initial: FrameView = {
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 }, focused: 1 as PaneId, zoomed: false,
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 39, rows: 25 } },
				{ id: 2 as PaneId, rect: { x: 40, y: 0, cols: 40, rows: 25 } },
			],
			lines: [], segments: [], titles: [],
		},
	};
	const [frame, setFrame] = createSignal<FrameView>(initial);
	const h = mockSurface();
	h.frame = frame;
	h.paneBackground = (at: HostPane): string =>
		at.pane == (1 as PaneId) ? "#010101" : "#020202";
	const built: HostPane[] = [];
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => {
			built.push(at);
			return <View style={{ flexGrow: 1 }} />;
		}} />), mockHost(), root as unknown as HostNode);
	try {
		let cards = borders(root);
		assert cards.length == 2 && built.length == 2;
		for (const card of cards) {
			assert card.left == 0 && card.top == 0;
			assert card.right == 0 && card.bottom == 0;
			assert card.borderRadius == 10;
			assert card.pointerEvents == "none";
		}
		const clips = roundedClips(root);
		assert clips.length == 2;
		for (const clip of clips) {
			assert clip.left == 0 && clip.top == 0;
			assert clip.right == 0 && clip.bottom == 0;
		}
		const bodies = terminalBodies(root);
		assert bodies.length == 2;
		for (const body of bodies) {
			assert body.top == h.metrics.rowHeight() - h.metrics.cellWidth();
			assert body.left == 0 && body.right == 0 && body.bottom == 0;
		}
		const filled = fills(root);
		assert filled.includes("#010101") && filled.includes("#020202"), filled.join(" ");
		assert cards[0].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.divider;
		setFrame({ ...frame(), layout: { ...frame().layout, focused: 2 as PaneId } });
		flush();
		cards = borders(root);
		assert cards[1].borderColor == DEFAULT_FRAME_LOOK.focusedDivider;
		assert built.length == 2;
		setFrame({ ...frame(), look: { ...frame().look, headers: false } });
		flush();
		for (const body of terminalBodies(root)) { assert body.top == 0; }
		assert built.length == 2;
		setFrame({ ...frame(), layout: { ...frame().layout, divider: { cols: 0, rows: 0 } } });
		flush();
		assert borders(root).length == 0;
		assert built.length == 2;
		assert built[0].host == (7 as HostId) && built[1].host == (7 as HostId);
	} finally { dispose(); }
}

test "headers consume only the rows the stacked divider reserves" {
	const h = mockSurface();
	const frame: FrameView = { ...h.frame(), look: DEFAULT_FRAME_LOOK,
		layout: { ...h.frame().layout, divider: { cols: 1, rows: 1 } } };
	assert paneHeaderRows(frame) == 1;
	assert paneHeaderRows({ ...frame,
		layout: { ...frame.layout, divider: { cols: 1, rows: 2 } } }) == 2;
	assert paneHeaderRows({ ...frame,
		look: { ...frame.look, headers: null } }) == 1;
	assert paneHeaderRows({ ...frame,
		look: { ...frame.look, headers: false } }) == 0;
	assert paneHeaderRows({ ...frame,
		layout: { ...frame.layout, divider: { cols: 0, rows: 0 } } }) == 0;
}

function stylesIn(root: MockNode): Style[] {
	const out: Style[] = root.style === null ? [] : [root.style as Style];
	for (const child of root.children) {
		for (const style of stylesIn(child)) { out.push(style); }
	}
	return out;
}

function pressIcon(root: MockNode, glyph: string): void {
	const hits = eventNodes(root, "onPointerDown")
		.filter((n: MockNode): boolean => mockToString(n).includes(glyph));
	if (hits.length == 0) { throw new Error(`no button draws ${glyph}`); }
	const e = neonEvent("pointerdown");
	e.button = 1;
	fireEventWith(hits[hits.length - 1], "onPointerDown", e);
	flush();
}

test "a hovered pane header offers split, zoom and close of that pane" {
	const initial: FrameView = {
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 }, focused: 1 as PaneId, zoomed: false,
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 39, rows: 25 } },
				{ id: 2 as PaneId, rect: { x: 40, y: 0, cols: 40, rows: 25 } },
			],
			lines: [], segments: [], titles: [],
		},
	};
	const [frame, setFrame] = createSignal<FrameView>(initial);
	const h = mockSurface();
	h.frame = frame;
	const commands: AppCommand[] = [];
	h.run = (c: AppCommand): void => { commands.push(c); };
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert !mockToString(root).includes(ICON_SPLIT_RIGHT);
		const headers = eventNodes(root, "onPointerEnter");
		assert headers.length == 2;
		fireEventWith(headers[1], "onPointerEnter", neonEvent("pointerenter"));
		flush();
		assert mockToString(headers[1]).includes(ICON_SPLIT_RIGHT);
		assert !mockToString(headers[0]).includes(ICON_SPLIT_RIGHT);
		assert stylesIn(headers[1]).some((s: Style): boolean =>
			s.paddingTop == 1 && s.flexDirection == "row");
		const second: HostPane = { host: 7 as HostId, pane: 2 as PaneId };
		pressIcon(headers[1], ICON_SPLIT_RIGHT);
		pressIcon(headers[1], ICON_SPLIT_DOWN);
		pressIcon(headers[1], ICON_ZOOM);
		pressIcon(headers[1], ICON_CLOSE);
		assert commands.length == 4;
		const right = commands[0];
		assert right.kind == AppCommandKind.SplitPane;
		if (right.kind == AppCommandKind.SplitPane) {
			assert right.axis == Axis.SideBySide && !right.before && right.pane == second;
		}
		const down = commands[1];
		assert down.kind == AppCommandKind.SplitPane;
		if (down.kind == AppCommandKind.SplitPane) {
			assert down.axis == Axis.Stacked && !down.before && down.pane == second;
		}
		const zoom = commands[2];
		assert zoom.kind == AppCommandKind.ZoomPane;
		if (zoom.kind == AppCommandKind.ZoomPane) { assert zoom.pane == second; }
		const close = commands[3];
		assert close.kind == AppCommandKind.ClosePane;
		if (close.kind == AppCommandKind.ClosePane) { assert close.pane == second; }
		setFrame({ ...frame(), layout: { ...frame().layout, zoomed: true } });
		flush();
		assert mockToString(headers[1]).includes(ICON_UNZOOM);
		assert !mockToString(headers[1]).includes(ICON_ZOOM);
		fireEventWith(headers[1], "onPointerLeave", neonEvent("pointerleave"));
		flush();
		assert !mockToString(root).includes(ICON_UNZOOM);
	} finally { dispose(); }
}

function px(v: number | string | null): float64 {
	if (typeof v === "number") { return v as float64; }
	throw new Error(`a pane frame box holds ${v ?? "null"}, not pixels`);
}

function boxesWhere(root: MockNode, pick: (s: Style) => boolean, floor: float64 = 0): Box[] {
	const out: Box[] = [];
	const style = root.style;
	if (style !== null && pick(style)) {
		const top = px(style.top);
		out.push({ left: px(style.left), top: top, width: px(style.width),
			height: style.height === null && style.bottom == 0 ? floor - top : px(style.height) });
	}
	for (const child of root.children) {
		for (const box of boxesWhere(child, pick, floor)) { out.push(box); }
	}
	return out;
}

function overlaps(a: Box, b: Box): boolean {
	return a.left < b.left + b.width && b.left < a.left + a.width &&
		a.top < b.top + b.height && b.top < a.top + a.height;
}

function bottomOf(b: Box): float64 {
	return b.top + b.height;
}

function describe(b: Box): string {
	return `${b.left},${b.top} ${b.width}x${b.height}`;
}

const MOST_CARD_UNDER_STRIP: float64 = 2;

function titleLineHeight(root: MockNode): float64 {
	let tallest: float64 = 0;
	for (const s of stylesIn(root)) {
		if (s.fontSize !== null && typeof s.height === "number") {
			tallest = Math.max(tallest, px(s.height));
		}
	}
	if (tallest == 0) { throw new Error("no header draws a title line"); }
	return tallest;
}

function stackedStripSits(strip: Box, cards: Box[], headers: float64[],
	titleLine: float64, gapPixels: float64): void {
	let gapTop: float64 = -1;
	let gapBottom: float64 = -1;
	for (let i: int32 = 0; i < cards.length; i++) {
		const card = cards[i];
		if (card.left >= strip.left + strip.width || strip.left >= card.left + card.width) { continue; }
		const covered = Math.min(bottomOf(card), bottomOf(strip)) -
			Math.max(card.top, strip.top);
		if (covered > MOST_CARD_UNDER_STRIP) {
			throw new Error(`strip ${describe(strip)} covers ${covered} px ` +
				`of card ${describe(card)}`);
		}
		if (bottomOf(card) <= strip.top + MOST_CARD_UNDER_STRIP) {
			gapTop = Math.max(gapTop, bottomOf(card));
			continue;
		}
		gapBottom = gapBottom < 0 ? card.top : Math.min(gapBottom, card.top);
		const titleTop = card.top + (headers[i] - titleLine) / 2;
		if (bottomOf(strip) > titleTop) {
			throw new Error(`strip ${describe(strip)} reaches the title ` +
				`row at ${titleTop} of card ${describe(card)}`);
		}
	}
	if (gapTop < 0 || gapBottom < 0) {
		throw new Error(`strip ${describe(strip)} lies between no two cards`);
	}
	if (gapBottom - gapTop != gapPixels) {
		throw new Error(`stacked gap ${gapBottom - gapTop}, expected ${gapPixels}`);
	}
	if (strip.top + strip.height / 2 != (gapTop + gapBottom) / 2) {
		throw new Error(`strip ${describe(strip)} is off the middle ` +
			`of the gap ${gapTop}..${gapBottom}`);
	}
}

function stripsSitInGaps(splits: Axis[], gapPixels: float64): void {
	const created = Workspace.create({ cols: 1, rows: 2 });
	if (!created.ok) { throw new Error("divider refused"); }
	const w = created.value;
	if (!w.apply({ kind: CommandKind.NewTab }, 80, 25).ok) { throw new Error("no tab"); }
	for (let i: int32 = 0; i < splits.length; i++) {
		const split = w.apply({ kind: CommandKind.Split, pane: (i % 2 + 1) as PaneId,
			axis: splits[i], before: false }, 80, 25);
		if (!split.ok) { throw new Error("split refused"); }
	}
	const tab = w.activeTab();
	if (tab === null) { throw new Error("no tab"); }
	const h = mockSurface();
	const [frame, _setFrame] = createSignal<FrameView>({
		host: 7 as HostId, inset: 4,
		look: { ...DEFAULT_FRAME_LOOK, gapPixels: gapPixels },
		layout: frameOf(tab, 80, 25, w.dividerCells, (id: PaneId): string => "").frameLayoutView(),
	});
	h.frame = frame;
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		const cards = boxesWhere(root, (s: Style): boolean =>
			s.position == "absolute" && s.overflow == "visible", 25 * h.metrics.rowHeight());
		const headers = terminalBodies(root).map((s: Style): float64 => px(s.top));
		const across = boxesWhere(root, (s: Style): boolean =>
			s.pointerEvents == "box-only" && s.cursor == "col-resize");
		const stacked = boxesWhere(root, (s: Style): boolean =>
			s.pointerEvents == "box-only" && s.cursor == "row-resize");
		const strips = boxesWhere(root, (s: Style): boolean => s.pointerEvents == "box-only");
		if (cards.length != splits.length + 1 || headers.length != cards.length ||
			strips.length != across.length + stacked.length) {
			throw new Error(`${cards.length} cards, ${headers.length} bodies, ` +
				`${strips.length} strips`);
		}
		if ((across.length > 0) != splits.includes(Axis.SideBySide) ||
			(stacked.length > 0) != splits.includes(Axis.Stacked)) {
			throw new Error(`${across.length} side-by-side strips, ` +
				`${stacked.length} stacked strips`);
		}
		for (const strip of across) {
			for (const card of cards) {
				if (overlaps(card, strip)) {
					throw new Error(`strip ${describe(strip)} on card ${describe(card)}`);
				}
			}
		}
		const titleLine = titleLineHeight(root);
		for (const strip of stacked) {
			stackedStripSits(strip, cards, headers, titleLine, h.metrics.cellWidth() + gapPixels);
		}
	} finally { dispose(); }
}

test "changing cell metrics fits every terminal body and keeps a column-wide stacked gap" {
	const h = mockSurface();
	const [width, setWidth] = createSignal<float64>(8);
	const [height, setHeight] = createSignal<float64>(16);
	h.metrics.cellWidth = width;
	h.metrics.rowHeight = height;
	const frame: FrameView = { ...h.frame(), look: DEFAULT_FRAME_LOOK,
		layout: { ...h.frame().layout, cols: 80, rows: 25, divider: { cols: 1, rows: 2 },
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 80, rows: 12 } },
				{ id: 2 as PaneId, rect: { x: 0, y: 14, cols: 80, rows: 11 } },
			] } };
	h.frame = accessor((): FrameView => frame);
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		for (const cell of [8.0, 10.5]) {
			setWidth(cell);
			setHeight(2 * cell);
			flush();
			const cards = stylesIn(root).filter((s: Style): boolean =>
				s.position == "absolute" && s.overflow == "visible");
			assert cards.length == 2;
			const bodies = terminalBodies(root);
			for (let i: int32 = 0; i < cards.length; i++) {
				const rect = frame.layout.panes[i].rect;
				assert px(cards[i].width) == rect.cols * cell;
				assert px(cards[i].height) - px(bodies[i].top) == rect.rows * height();
			}
			assert px(cards[1].top) - (px(cards[0].top) + px(cards[0].height)) == cell;
		}
	} finally { dispose(); }
}

test "a side-by-side grab strip stays off every card; a stacked one is centred on its gap, covers at most 2 px of each card and never the title row" {
	stripsSitInGaps([Axis.Stacked], 0);
	stripsSitInGaps([Axis.SideBySide, Axis.Stacked], 0);
	stripsSitInGaps([Axis.SideBySide, Axis.Stacked, Axis.Stacked], 0);
	stripsSitInGaps([Axis.SideBySide, Axis.Stacked], 4);
}

test "a pane title shows its path from ~, marks a working agent and nothing for an idle one" {
	const [state, setState] = createSignal<ProgramState>(ProgramState.Idle);
	const h = mockSurface();
	const [frame, _setFrame] = createSignal<FrameView>({
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 }, focused: 1 as PaneId, zoomed: false,
			panes: [{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 80, rows: 25 } }],
			lines: [], segments: [], titles: [],
		},
	});
	h.frame = frame;
	h.hosts = accessor((): SidebarHost[] => {
		const tab: SidebarTab = {
			id: 1, session: 1, title: "shell", active: true, attention: false,
			panes: [{ id: 1, title: "shell", cwd: "/Users/me/src", branch: "", focused: true, badge: "", argv: [] }],
		};
		return [{
			home: "/Users/me",
			id: 7, label: "local", state: "", latency: "", reason: "",
			header: true, shown: true, live: true, tabs: [tab],
			sessions: [{ id: 1, name: "Work", named: true, cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false, active: true, tabs: [tab] }],
			agents: [{
				id: "", pane: 1, session: 1, sessionName: "Work", repo: "", title: "task",
				app: "Pi", state: state(), need: ProgramNeed.None,
				progress: -1, message: "", focused: true,
			}],
			metadataError: "",
		}];
	});
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert !stylesIn(root).some((s: Style): boolean =>
			s.width == 16 && s.height == 16 && s.justifyContent == "center");
		assert mockToString(root).includes("~/src") && !mockToString(root).includes("/Users/me"),
			mockToString(root);
		setState(ProgramState.Working);
		flush();
		const turn = (): string => stylesIn(root).map((s: Style): string => s.transform ?? "")
			.filter((t: string): boolean => t.startsWith("rotate(")).join(",");
		const first = turn();
		assert first != "", mockToString(root);
		const start = performance.now();
		while (turn() == first && performance.now() - start < 2000) {
			await sleepAsync(10);
			flush();
		}
		assert turn() != first, "the spinner did not turn";
	} finally { dispose(); }
}

function sourcesForPaneCard(name: string): ViewSources {
	const dir = `${cwd()}/out/paneCardTest/${name}`;
	const _gone = removeAll(dir);
	if (!ensureDir(`${dir}/config`).ok) { throw new Error(`cannot create ${dir}/config`); }
	return {
		file: `${dir}/config/views.ms`,
		api: `${cwd()}/assets/haro`,
		neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	};
}

test "pane header registered via UserViews shows qualified pane ids and falls back to stock after deregistration" {
	const s = sourcesForPaneCard("paneHeader");
	const viewSrc = "import { HaroViews, NeonNode, View, Text, ViewProps } from \"haro/views\";\n" +
		"function PaneHeaderView(props: ViewProps): NeonNode {\n" +
		"\treturn <View><Text>{props.input ?? \"\"}</Text></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { other: PaneHeaderView, paneHeader: PaneHeaderView };\n";
	if (!writeFile(s.file, viewSrc).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const initial: FrameView = {
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 }, focused: 1 as PaneId, zoomed: false,
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 39, rows: 25 } },
				{ id: 2 as PaneId, rect: { x: 40, y: 0, cols: 40, rows: 25 } },
			],
			lines: [], segments: [], titles: [],
		},
	};
	const h = mockSurface();
	h.frame = accessor((): FrameView => initial);
	const commands: AppCommand[] = [];
	h.run = (c: AppCommand): void => { commands.push(c); };
	const built: HostPane[] = [];
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		header={paneHeaderAdapter(views)}
		pane={(at: HostPane): NeonNode => { built.push(at); return <View style={{ flexGrow: 1 }} />; }} />),
		mockHost(), root as unknown as HostNode);
	try {
		flush();
		assert !mockToString(root).includes('"pane":'),
			`negative: stock before reload has no pane id: ${mockToString(root)}`;
		const loaded = views.reload();
		flush();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const str = mockToString(root);
		for (const id of [1, 2]) {
			const at: HostPane = { host: 7 as HostId, pane: id as PaneId };
			assert str.includes(JSON.stringify(at)), `missing ${JSON.stringify(at)}: ${str}`;
		}
		assert built.length == 2, `body mounts: ${built.length}`;
		assert writeFile(s.file, viewSrc.replace(", paneHeader: PaneHeaderView", "")).ok;
		const unloaded = views.reload();
		flush();
		assert unloaded.ok, unloaded.ok ? "" : unloaded.error;
		assert unloaded.value.join(",") == "other";
		const after = mockToString(root);
		assert !after.includes('"pane":'), `expected no pane ids after removal: ${after}`;
		const headers = eventNodes(root, "onPointerEnter");
		assert headers.length == 2, `expected 2 headers: ${headers.length}`;
		fireEventWith(headers[1], "onPointerEnter", neonEvent("pointerenter"));
		flush();
		assert mockToString(headers[1]).includes(ICON_CLOSE),
			`expected stock ICON_CLOSE after fallback: ${mockToString(headers[1])}`;
		pressIcon(headers[1], ICON_CLOSE);
		const closeCmd = commands[commands.length - 1];
		assert closeCmd.kind == AppCommandKind.ClosePane,
			`expected ClosePane: ${closeCmd.kind.toString()}`;
		if (closeCmd.kind == AppCommandKind.ClosePane) {
			const target: HostPane = { host: 7 as HostId, pane: 2 as PaneId };
			assert closeCmd.pane == target, `close target: ${JSON.stringify(closeCmd.pane)}`;
		}
		assert built.length == 2, `body mounts after reload: ${built.length}`;
		assert errors.length == 0, `unexpected errors: ${errors.join("\n")}`;
	} finally {
		dispose();
		views.close();
	}
}
