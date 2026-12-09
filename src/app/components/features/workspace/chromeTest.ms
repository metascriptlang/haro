import { accessor, createSignal, Setter } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { Dispose } from "../../../../../../neon/src/core/types";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { Style } from "../../../../../../neon/src/render/style";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, MockNode, fireEventWith, mockHost, mockNode,
	mockToString, render,
} from "../../../../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, HaroSurface, HostId, TabRenameView, SidebarAgent, SidebarHost,
	SidebarTab, TabId, CARD_RADIUS, CHROME_ALERT, CHROME_BUSY, CHROME_DONE, CHROME_ICON_SIZE,
	CHROME_IDLE, CHROME_HAIRLINE, CHROME_SELECTED, ICON_CLOSE, ICON_PANEL_LEFT, ICON_PLUS,
	ICON_SERVER, ICON_SETTINGS, ProgramNeed, SPINNER_FRAMES,
	AgentStatus, PaneId, spinFrameAt, ProgramState, TitleStrip, sidebarPixels,
} from "../../../../surface/surface";
import { CHROME_FONT_FAMILY, ICON_FONT_FAMILY } from "../../../theme";
import { eventNodes, mockSurface, sharedMark } from "../../../surfaceTestSupport";
import {
	EDGE, ICON_GLYPH_RISE, PANE_MARGIN, paneRightMargin, StatusBar, TAB_HEIGHT, TAB_RADIUS,
	TabBar, TopBar, resumeText,
} from "./chrome";
import { VoidHost, VoidNode, createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
import { NodeRef, Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba, trs2d, vec2 } from "../../../../../../void/src/void2d/types";
import { placeLabel, TextRegime } from "../../../../../../void/src/void2d/labelText";
import { textLayout } from "../../../../../../void/src/void2d/render";
import { DEFAULT_FONT } from "../../../../../../void/src/void2d/font";
import { registerChromeFont } from "../../ui/chromeText";
import { GridNavigation } from "../../layout/gridNavigation";
import { PixelRatio } from "../../../../../../neon/src/api/pixelRatio";
import { publishScale } from "../../../../../../neon/src/api/dimensions";
import { PaneFrame, paneHeaderHeight } from "./paneFrame";

function machine(id: int32, shown: boolean): SidebarHost {
	const tabs: SidebarTab[] = [
		{ id: 1, session: 1, title: "shell", active: shown,
			attention: false, panes: [{ id: 1, title: "shell",
				cwd: "~/project", branch: "main", focused: true, badge: "", argv: [] }] },
		{ id: 2, session: 1, title: "build", active: false,
			attention: true, panes: [{ id: 2, title: "build",
				cwd: "", branch: "", focused: false, badge: "", argv: [] }] },
	];
	return {
		id: id, label: id == 0 ? "local" : "remote", shown: shown,
		state: "", latency: "", reason: "", header: true, live: true,
		tabs: tabs,
		sessions: [{ id: 1, name: "Work", named: true,
			cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false, active: true, tabs: tabs }],
		agents: [], metadataError: "",
	};
}

function reportedTab(state: ProgramState): SidebarHost {
	let shown = machine(7, true);
	shown.agents = [{
		id: "", pane: 1, session: 1, sessionName: "Work", repo: "", title: "task",
		app: "Pi", state: state, need: ProgramNeed.None,
		progress: -1, message: "", focused: true,
	}];
	return shown;
}

interface Rig {
	root: MockNode;
	commands: AppCommand[];
	setHosts: Setter<SidebarHost[]>;
	setRename: Setter<TabRenameView | null>;
	dispose: Dispose;
}

function rig(): Rig {
	const [hosts, setHosts] = createSignal<SidebarHost[]>([
		machine(0, false), machine(7, true),
	]);
	const [rename, setRename] = createSignal<TabRenameView | null>(null);
	const commands: AppCommand[] = [];
	const base = mockSurface();
	const haro: HaroSurface = {
		...base, hosts: hosts, tabRename: rename,
		frame: accessor(() => ({
			...base.frame(), layout: { ...base.frame().layout, cols: 100 },
		})),
		run: (c: AppCommand): void => { commands.push(c); },
	};
	const root = mockNode("root");
	const dispose = render(element(<View>
		<TabBar haro={haro} /><StatusBar haro={haro} />
	</View>), mockHost(), root as unknown as HostNode);
	return { root: root, commands: commands, setHosts: setHosts,
		setRename: setRename, dispose: dispose };
}

function styles(root: MockNode): Style[] {
	const out: Style[] = [];
	const style = root.style;
	if (style !== null) { out.push(style); }
	for (const child of root.children) {
		for (const childStyle of styles(child)) { out.push(childStyle); }
	}
	return out;
}

function glyphButton(vh: VoidHost, glyph: string): VoidNode {
	for (const node of vh.tree.nodes) {
		if (node === null || !node.isText || vh.describe(node).text != glyph) { continue; }
		const button = vh.tree.parentOf(node);
		if (button !== null) { return button; }
	}
	throw new Error(`no control draws ${glyph}`);
}

function press(node: MockNode, button: int32): void {
	const e = neonEvent("pointerdown");
	e.button = button;
	fireEventWith(node, "onPointerDown", e);
	flush();
}

test "double click edits a host-qualified Tab and submits its explicit name" {
	const r = rig();
	try {
		const tab = eventNodes(r.root, "onPointerDown")[0];
		press(tab, 1);
		press(tab, 1);
		const begin = r.commands[r.commands.length - 1];
		assert begin.kind == AppCommandKind.BeginTabRename;
		if (begin.kind != AppCommandKind.BeginTabRename) { return; }
		assert begin.tab.host == (7 as HostId) && begin.tab.tab == (1 as TabId);
		r.setRename({ ...begin.tab, title: "shell" });
		flush();
		const fields = eventNodes(r.root, "onChangeText");
		assert fields.length == 1;
		const change = neonEvent("change");
		change.value = "Compile";
		fireEventWith(fields[0], "onChangeText", change);
		flush();
		const submit = eventNodes(r.root, "onSubmitEditing");
		assert submit.length == 1;
		fireEventWith(submit[0], "onSubmitEditing", neonEvent("submit"));
		const named = r.commands[r.commands.length - 1];
		assert named.kind == AppCommandKind.SetTabTitle;
		if (named.kind == AppCommandKind.SetTabTitle) {
			assert named.tab.host == (7 as HostId);
			assert named.tab.tab == (1 as TabId) && named.title == "Compile";
		}
	} finally { r.dispose(); }
}

test "tab chrome displays the resolved name without a second ordinal" {
	const r = rig();
	try {
		const text = mockToString(r.root);
		assert text.includes(">shell<"), text;
		assert !text.includes("1  shell"), text;
	} finally { r.dispose(); }
}

test "chrome labels use the UI and icon fonts inside their lines, and the selected tab is muted and evenly padded" {
	const r = rig();
	try {
		const all = styles(r.root);
		const background = mockSurface().theme().background;
		assert all.some((s: Style): boolean => s.backgroundColor == background);
		const labels = all.filter((s: Style): boolean => s.fontFamily !== null);
		assert labels.length > 0;
		for (const label of labels) {
			const family = label.fontFamily;
			assert family == CHROME_FONT_FAMILY || family == ICON_FONT_FAMILY, `${family}`;
			const size = label.fontSize;
			const line = label.height;
			if (typeof size === "number" && typeof line === "number") {
				assert size < line, `${family} at ${size} in a ${line} line`;
			}
		}
		assert CHROME_SELECTED != background;
		assert all.some((s: Style): boolean =>
			s.backgroundColor == CHROME_SELECTED && s.borderRadius == TAB_RADIUS &&
			(s.borderWidth ?? 0) > 0 && s.borderColor == CHROME_HAIRLINE &&
			s.height == TAB_HEIGHT && points(s.paddingTop) > 0 && s.paddingTop == s.paddingBottom);
		const text = mockToString(r.root);
		assert text.includes('numberOfLines="1" ellipsizeMode="tail"');
	} finally { r.dispose(); }
}

test "default bars show only the selected machine and real session data" {
	const r = rig();
	try {
		const text = mockToString(r.root);
		assert text.includes("shell") && text.includes("build");
		assert text.includes(">remote<") && text.includes(">main<"), text;
		assert text.includes(">0 agents<") && !text.includes("need"), text;
		assert !text.includes("This computer");
		assert r.commands.length == 0;
	} finally { r.dispose(); }
}

test "tab bar runs typed select, close and create commands on its machine" {
	const r = rig();
	try {
		const buttons = eventNodes(r.root, "onPointerDown");
		assert buttons.length == 7;
		press(buttons[2], 1);
		press(buttons[0], 3);
		press(buttons[2], 3);
		press(buttons[4], 1);
		assert r.commands.length == 4;
		const selected = r.commands[0];
		assert selected.kind == AppCommandKind.SelectTab;
		if (selected.kind == AppCommandKind.SelectTab) {
			assert selected.tab.host == (7 as HostId);
			assert selected.tab.tab == (2 as TabId);
		}
		for (let i: int32 = 1; i <= 2; i++) {
			const closed = r.commands[i];
			assert closed.kind == AppCommandKind.CloseTabAt;
			if (closed.kind == AppCommandKind.CloseTabAt) {
				assert closed.tab.host == (7 as HostId);
				assert closed.tab.tab == (i as TabId);
			}
		}
		const created = r.commands[3];
		assert created.kind == AppCommandKind.NewTab;
		if (created.kind == AppCommandKind.NewTab) {
			const host = created.host;
			assert host !== null;
			if (host !== null) { assert host == (7 as HostId); }
		}
		for (const button of buttons) { press(button, 2); }
		assert r.commands.length == 4;
		press(buttons[3], 1);
		assert r.commands[4].kind == AppCommandKind.StartWindowDrag;
	} finally { r.dispose(); }
}

test "sidebar footer aligns add machine and settings to the right in both widths" {
	registerChromeFont();
	const [cols, setCols] = createSignal<int32>(20);
	const commands: AppCommand[] = [];
	const haro: HaroSurface = { ...mockSurface(), sidebarCols: cols,
		run: (command: AppCommand): void => { commands.push(command); } };
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const dispose = render(element(<StatusBar haro={haro} />), vh.host, vh.root);
	try {
		for (const width of [20, 12]) {
			setCols(width);
			flush();
			vh.layout(520.0, 28.0, 2.0);
			const settingsNode = glyphButton(vh, ICON_SETTINGS);
			const columnNode = vh.tree.parentOf(settingsNode);
			const barNode = columnNode === null ? null : vh.tree.parentOf(columnNode);
			assert columnNode !== null && barNode !== null;
			const column = vh.describe(columnNode);
			const bar = vh.describe(barNode);
			const add = vh.describe(glyphButton(vh, ICON_SERVER));
			const settings = vh.describe(settingsNode);
			assert column.w == sidebarPixels(width, haro.metrics.cellWidth()),
				`${width} columns: footer ${column.w} wide under the sidebar`;
			assert column.x <= add.x && add.x + add.w <= settings.x &&
				settings.x + settings.w <= column.x + column.w;
			assert settings.x - (add.x + add.w) < add.w, "the two buttons sit together";
			assert column.x + column.w - (settings.x + settings.w) < add.x - column.x,
				`${width} columns: the pair leans right in ${column.x}..${column.x + column.w}`;
			const buttons = [add, settings];
			const before = commands.length;
			for (const button of buttons) {
				assert button.w == button.h;
				assert Math.abs(button.y + button.h / 2 - (bar.y + bar.h / 2)) <= ICON_GLYPH_RISE;
				const x = button.x + button.w / 2;
				const y = button.y + button.h / 2;
				vh.pointerDown(x, y, 1);
				vh.pointerUp(x, y, 1);
			}
			assert commands.length == before + 2;
			assert commands[before].kind == AppCommandKind.AddHost;
			assert commands[before + 1].kind == AppCommandKind.OpenConfig;
		}
	} finally { dispose(); }
}

test "machine changes refresh bars without terminal ownership or implicit commands" {
	const r = rig();
	try {
		let local = machine(0, true);
		local.sessions[0].name = "Other";
		local.tabs[0].title = "editor";
		r.setHosts([local, machine(7, false)]);
		flush();
		const text = mockToString(r.root);
		assert text.includes(">This computer<") && text.includes("editor");
		assert !text.includes(">remote<");
		assert r.commands.length == 0;
	} finally { r.dispose(); }
}

test "without a native title strip the top bar leaves one margin on both sides of the tabs" {
	const root = mockNode("root");
	const dispose = render(element(<TopBar haro={mockSurface()} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert styles(root).some((s: Style): boolean =>
			s.height == TAB_HEIGHT + 2 * PANE_MARGIN && s.alignItems == "center" &&
			s.paddingTop == s.paddingBottom);
	} finally { dispose(); }
}

function points(v: number | string | null): float64 {
	return typeof v === "number" ? v as float64 : 0;
}

function roundDot(s: Style, fill: string): boolean {
	const side = s.width;
	const radius = s.borderRadius;
	return s.backgroundColor == fill && typeof side === "number" && s.height == side &&
		typeof radius === "number" && radius * 2 == side;
}

test "the status bar sets resume, machine, branch and agents apart as the reference does" {
	const r = rig();
	try {
		const all = styles(r.root);
		assert all.some((s: Style): boolean => s.flexDirection == "row" &&
			s.paddingTop == ICON_GLYPH_RISE);
		const dots = all.filter((s: Style): boolean => roundDot(s, CHROME_IDLE));
		assert dots.length == 2, `${dots.length} idle dots for resume and agents`;
		const items = all.filter((s: Style): boolean => s.flexDirection == "row" &&
			s.flexShrink == 1 && s.minWidth == 0 && points(s.marginRight) > 0);
		assert items.length == 3, `${items.length} spaced items`;
		const gap = points(items[0].marginRight);
		assert items.every((s: Style): boolean => s.marginRight == gap);
		assert dots.every((s: Style): boolean => points(s.marginRight) < gap);
		const text = mockToString(r.root);
		assert text.includes(">Resume off<") && text.includes(">remote<") && text.includes(">main<") &&
			text.includes(">0 agents<"), text;
		assert text.indexOf(">Resume off<") < text.indexOf(">remote<"), text;
	} finally { r.dispose(); }
}

test "the bars lay out on a Void host, whose paragraphs hold one font size each" {
	registerChromeFont();
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const base = mockSurface();
	const blocked = reportedTab(ProgramState.Blocked);
	const haro: HaroSurface = { ...base, hosts: accessor((): SidebarHost[] => [blocked]) };
	const dispose = render(element(<View>
		<TabBar haro={haro} /><StatusBar haro={haro} />
	</View>), vh.host, vh.root);
	try {
		vh.layout(900.0 as float32, 60.0 as float32);
	} finally { dispose(); }
}

test "tab pills and their status marks stay centred as the bar resizes" {
	registerChromeFont();
	const [strip, setStrip] = createSignal<TitleStrip>({ height: 32, leading: 69 });
	const working = reportedTab(ProgramState.Working);
	const haro: HaroSurface = { ...mockSurface(), titleBar: strip,
		hosts: accessor((): SidebarHost[] => [working]) };
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const dispose = render(element(<View><TopBar haro={haro} /></View>), vh.host, vh.root);
	try {
		for (const height of [32, 60, 39]) {
			setStrip({ height: height, leading: 69 });
			flush();
			vh.layout(900.0, 100.0, 2.0);
			const controls: VoidNode[] = [
				glyphButton(vh, ICON_PANEL_LEFT), glyphButton(vh, ICON_CLOSE), glyphButton(vh, ICON_PLUS),
			];
			let rings: int32 = 0;
			let titles: int32 = 0;
			for (const node of vh.tree.nodes) {
				if (node === null) { continue; }
				const s = node.style;
				if (s === null) { continue; }
				const text = node.isText ? vh.describe(node).text : "";
				if (s.borderColor == CHROME_IDLE) {
					const box = vh.describe(node);
					assert Math.abs(box.w - box.h) <= 0.5, `ring ${box.w}x${box.h}`;
					assert Math.abs(box.y * 2 + box.h - height) <= 1;
					const mark = vh.tree.parentOf(node);
					assert mark !== null;
					const slot = vh.tree.parentOf(mark);
					assert slot !== null;
					const slotBox = vh.describe(slot);
					assert slotBox.w == slotBox.h && slotBox.w >= box.w;
					assert slotBox.y * 2 + slotBox.h == height;
					assert Math.abs(2 * (box.x - slotBox.x) + box.w - slotBox.w) <= 1;
					rings++;
				} else if (text == "shell" || text == "build") {
					const box = vh.describe(node);
					const offset = s.top;
					assert typeof offset != "string";
					const lineTop = box.y - (offset ?? 0);
					assert Math.abs(lineTop * 2 + box.h - height) <= 1;
					titles++;
				} else if (s.borderRadius == TAB_RADIUS) {
					controls.push(node);
				}
			}
			for (const control of controls) {
				const box = vh.describe(control);
				assert box.y * 2 + box.h == height,
					`bar ${height}: y=${box.y}, h=${box.h}`;
				if (control.style?.borderRadius == TAB_RADIUS) { assert box.h == TAB_HEIGHT; }
			}
			assert controls.length == 5, `${controls.length} tab controls measured`;
			assert rings == 1 && titles == 2, `${rings} rings, ${titles} titles`;
		}
	} finally { dispose(); }
}

function inkMidY(label: NodeRef, scale: float32): float64 {
	label.textLayout();
	const payload = label.scene.payloads[label.id.index];
	const origin = label.localToGlobal(vec2(0.0, 0.0));
	const world = trs2d(origin.x, origin.y, 0.0, 1.0, 1.0);
	const placed = placeLabel(payload, world, scale);
	if (placed.regime != TextRegime.PixelExact || placed.placed.length == 0) {
		throw new Error("expected rendered ink in the chrome label");
	}
	let top: float32 = 1e30;
	let bottom: float32 = -1e30;
	for (const glyph of placed.placed) {
		if (glyph.w <= 0 || glyph.h <= 0) { continue; }
		top = Math.min(top, glyph.y);
		bottom = Math.max(bottom, glyph.y + glyph.h);
	}
	return Math.floor(origin.y * scale) + (top + bottom) / 2;
}

test "tab title ink is vertically centred for digits and ellipsized names" {
	registerChromeFont();
	const [hosts, setHosts] = createSignal<SidebarHost[]>([]);
	const haro: HaroSurface = { ...mockSurface(), hosts };
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const dispose = render(element(<TabBar haro={haro} />), vh.host, vh.root);
	try {
		const long = "RELEASE-THIS-LONG-UPPERCASE-BUILD-agypq";
		for (const title of ["1", "2", "3", long]) {
			let host = reportedTab(ProgramState.Working);
			host.sessions[0].tabs[0].title = title;
			setHosts([host]);
			for (const scale of [1.0 as float32, 2.0 as float32]) {
				vh.layout(900.0, 64.0, scale);
				const node = vh.tree.nodes.find(n =>
					n !== null && n.isText && vh.describe(n).text == title);
				const pill = vh.tree.nodes.find(n => n?.style?.borderRadius == TAB_RADIUS);
				assert node !== null && node.para !== null && pill !== null;
				if (title == long) {
					assert node.para.textLayout().glyphs.length < long.length;
				}
				const box = vh.describe(pill);
				const dy = inkMidY(node.para, scale) - (box.y + box.h / 2) * scale;
				assert Math.abs(dy) <= 1, `${title} at ${scale}x: ink offset ${dy} device px`;
			}
		}
	} finally { dispose(); }
}

test "window resize gives spare pixels to both sides of navigation and whole rows to the terminal" {
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const [bar, setBar] = createSignal<float64>(32);
	const [row, setRow] = createSignal<float64>(20);
	const dispose = render(element(<GridNavigation rowHeight={row} reserved={14}
		bar={() => <View style={{ width: 33, height: bar() }} />}
		body={() => <View style={{ flexGrow: 1, paddingTop: 14 }}>
			<View style={{ width: 37, flexGrow: 1 }} /></View>} />), vh.host, vh.root);
	try {
		const scale = PixelRatio.get();
		for (const base of [32, 57]) {
			setBar(base);
			for (const cell of [16, 20]) {
				setRow(cell);
				for (const room of [200, 201, 217, 220, 199]) {
					flush();
					vh.layout(300.0, (base + 14 + room) as float32, scale as float32);
					const boxes = vh.tree.nodes.flatMap((n) => n !== null &&
						(n.style?.width == 33 || n.style?.width == 37) ? [vh.describe(n)] : []);
					assert boxes.length == 2;
					const [nav, terminal] = boxes;
					const below = terminal.y - 14 - (nav.y + nav.h);
					assert Math.abs(nav.y - below) * scale <= 1, `padding ${nav.y} vs ${below}`;
					assert terminal.h == room - room % cell, `grid ${terminal.h} of ${room}`;
				}
			}
		}
	} finally { dispose(); }
}

test "the first tab starts at the snapped pane border and sits halfway from window top to pane top" {
	registerChromeFont();
	const scale = PixelRatio.get();
	const fontScale = PixelRatio.getFontScale();
	publishScale(2, fontScale);
	const [inset, setInset] = createSignal<float64>(0);
	const [cell, setCell] = createSignal<float64>(8);
	const base = mockSurface();
	const h: HaroSurface = { ...base,
		titleBar: accessor((): TitleStrip => ({ height: 32, leading: 69 })),
		hosts: accessor((): SidebarHost[] => [machine(7, true)]),
		metrics: { ...base.metrics, cellWidth: cell, rowHeight: accessor((): float64 => 19.5) },
		frame: accessor(() => ({ ...base.frame(), inset: inset(), look: { ...base.frame().look, gapPixels: 4 },
			layout: { ...base.frame().layout, cols: 204, rows: 53, divider: { cols: 1, rows: 2 },
			panes: [{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 101, rows: 53 } },
				{ id: 2 as PaneId, rect: { x: 102, y: 0, cols: 102, rows: 53 } }] } })),
	};
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const header = (): float64 => paneHeaderHeight(h.frame(), h.metrics);
	const dispose = render(element(<View style={{ flexGrow: 1 }}>
		<GridNavigation rowHeight={h.metrics.rowHeight} reserved={header() + 2 * inset()}
			paneInset={(): float64 => inset()}
			bar={() => <TopBar haro={h} />}
			body={() => <View style={{ flexGrow: 1, flexDirection: "row" }}>
				<View style={{ width: 160 }} />
				<View style={{ flexGrow: 1, marginRight: paneRightMargin(h) }}>
					<View style={{ height: header() }} />
					<PaneFrame haro={h} remainderAtLeft={() => true} pane={() => <View />} />
				</View>
			</View>} />
		<StatusBar haro={h} />
	</View>), vh.host, vh.root);
	try {
		for (const padding of [0, 4, 16]) {
			setInset(padding);
			flush();
			for (const extra of [0, 1, 3]) {
				setCell(8 + extra / 2.0);
				flush();
				const width = 160 + 204 * cell() + padding + Math.max(padding as float64, cell() + 4) + extra;
				const height = 1129 + 3 * padding + extra;
				vh.layout(width as float32, height as float32, 2);
				const tabs = vh.tree.nodes.flatMap((n) => n !== null &&
					n.style?.borderRadius == TAB_RADIUS ? [vh.describe(n)] : []);
				const panes = vh.tree.nodes.flatMap((n) => n !== null &&
					n.style?.pointerEvents == "none" && n.style?.borderRadius == CARD_RADIUS ? [vh.describe(n)] : []);
				assert tabs.length == 2 && panes.length == 2;
				panes.sort((a, b) => a.x - b.x);
				const split = panes[1].x - panes[0].x - panes[0].w;
				const edge = width - panes[1].x - panes[1].w;
				assert split == cell() + 4 && edge == Math.max(padding as float32, split),
					`cell ${cell()}, padding ${padding}: split ${split}, right edge ${edge}`;
				const t = tabs[0];
				const p = panes[0];
				const below = p.y - t.y - t.h;
				assert t.x == p.x && t.y == below,
					`${width}x${height}: left ${t.x}/${p.x}; above/below ${t.y}/${below}`;
			}
		}
	} finally { dispose(); publishScale(scale, fontScale); }
}

test "the top bar keeps the traffic lights clear and drags the window only from its bare strip" {
	const base = mockSurface();
	const commands: AppCommand[] = [];
	const haro: HaroSurface = { ...base,
		hosts: accessor((): SidebarHost[] => [machine(7, true)]),
		titleBar: accessor((): TitleStrip => ({ height: 60, leading: 69 })),
		run: (c: AppCommand): void => { commands.push(c); } };
	const root = mockNode("root");
	const dispose = render(element(<TopBar haro={haro} />),
		mockHost(), root as unknown as HostNode);
	try {
		const all = styles(root);
		assert all.some((s: Style): boolean => s.height == 60 && s.flexDirection == "row");
		assert all.some((s: Style): boolean => s.paddingLeft == 69 + EDGE);
		const pressable = eventNodes(root, "onPointerDown");
		const drags = pressable.filter((n: MockNode): boolean => {
			const before = commands.length;
			const e = neonEvent("pointerdown");
			e.button = 1;
			fireEventWith(n, "onPointerDown", e);
			const dragged = commands.length > before &&
				commands[commands.length - 1].kind == AppCommandKind.StartWindowDrag;
			return dragged;
		});
		assert drags.length == 2, `${drags.length} of ${pressable.length}`;
		assert commands.some((c: AppCommand): boolean => c.kind == AppCommandKind.ToggleSidebar);
		assert commands.some((c: AppCommand): boolean => c.kind == AppCommandKind.SelectTab);
		assert commands.filter((c: AppCommand): boolean =>
			c.kind == AppCommandKind.StartWindowDrag).length == 2;
	} finally { dispose(); }
}

test "a double-click on the bare strip asks the window for its title bar action on the release" {
	const r = rig();
	try {
		const spacer = eventNodes(r.root, "onPointerUp");
		assert spacer.length == 1, `${spacer.length}`;
		const fire = (name: string, x: number): void => {
			const e = neonEvent(name == "onPointerDown" ? "pointerdown" : "pointerup");
			e.button = 1;
			e.x = x;
			fireEventWith(spacer[0], name, e);
		};
		fire("onPointerDown", 10);
		fire("onPointerUp", 10);
		fire("onPointerDown", 11);
		assert r.commands.map((c: AppCommand): string => c.kind.toString()).join(",") == "StartWindowDrag";
		fire("onPointerUp", 11);
		assert r.commands.length == 2 && r.commands[1].kind == AppCommandKind.TitleBarDoubleClick;
		fire("onPointerDown", 10);
		fire("onPointerDown", 10);
		fire("onPointerUp", 40);
		assert r.commands.length == 3 && r.commands[2].kind == AppCommandKind.StartWindowDrag,
			r.commands.map((c: AppCommand): string => c.kind.toString()).join(",");
	} finally { r.dispose(); }
}

test "status counts use singular only for one item" {
	const r = rig();
	try {
		let only = machine(7, true);
		only.agents = [{
			id: "", pane: 1, session: 1, sessionName: "Work", repo: "", title: "task",
			app: "Pi", state: ProgramState.Blocked, need: ProgramNeed.None,
			progress: -1, message: "", focused: true,
		}];
		r.setHosts([only]);
		flush();
		const text = mockToString(r.root);
		assert text.includes(">1 agent<") && text.includes(" · 1 needs you"), text;
		assert !text.includes("1 agents") && !text.includes("1 need you");
		only.agents = [only.agents[0], { ...only.agents[0], pane: 2 }];
		r.setHosts([only]);
		flush();
		const both = mockToString(r.root);
		assert both.includes(">2 agents<") && both.includes(" · 2 need you"), both;
	} finally { r.dispose(); }
}

function stylesIn(root: MockNode): Style[] {
	const out: Style[] = root.style === null ? [] : [root.style as Style];
	for (const child of root.children) {
		for (const style of stylesIn(child)) { out.push(style); }
	}
	return out;
}

test "a pane's state mark is the agents' mark: a turning arc for working, a dot for done and a ring for idle" {
	const [state, setState] = createSignal<ProgramState>(ProgramState.Idle);
	const root = mockNode("root");
	const dispose = render(element(<AgentStatus state={state()} showLabel={true} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert stylesIn(root).some((s: Style): boolean => s.borderColor == CHROME_IDLE), mockToString(root);
		assert !stylesIn(root).some((s: Style): boolean => s.transform?.startsWith("rotate(") ?? false);
		setState(ProgramState.Working);
		flush();
		assert stylesIn(root).some((s: Style): boolean => s.transform?.startsWith("rotate(") ?? false);
		assert !mockToString(root).includes(SPINNER_FRAMES[0]);
		setState(ProgramState.Done);
		flush();
		assert stylesIn(root).some((s: Style): boolean => s.backgroundColor == CHROME_DONE);
	} finally { dispose(); }
}

test "every spinner reads its turn from one clock, so spinners mounted apart turn together" {
	let step: float64 = 1;
	while (spinFrameAt(step) == 0 && step < 60000) { step += 1; }
	assert spinFrameAt(0) == 0 && spinFrameAt(step - 1) == 0 && spinFrameAt(step) == 1, `step ${step}`;
	assert spinFrameAt(step * SPINNER_FRAMES.length) == 0;
	const now = 1765000000000.0;
	assert spinFrameAt(now) == spinFrameAt(now - (now % step) + step / 2);
}

test "a blocked or failed agent says it needs you on a tinted pill" {
	const [state, setState] = createSignal<ProgramState>(ProgramState.Blocked);
	const root = mockNode("root");
	const dispose = render(element(<AgentStatus state={state()} showLabel={true} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert mockToString(root).includes("Needs you"), mockToString(root);
		assert stylesIn(root).some((s: Style): boolean => {
			const fill = s.backgroundColor ?? "";
			return fill.startsWith(CHROME_ALERT) && fill.length > CHROME_ALERT.length &&
				(s.borderRadius ?? 0) > 0;
		}), "Needs you sits on a translucent alert tint";
		setState(ProgramState.Error);
		flush();
		assert mockToString(root).includes("Needs you");
		setState(ProgramState.Done);
		flush();
		assert !mockToString(root).includes("Needs you");
	} finally { dispose(); }
}

test "tabs draw the agents' shared status mark and hide it for idle" {
	const size = sharedMark(ProgramState.Done, CHROME_DONE).width;
	const r = rig();
	try {
		const show = (state: ProgramState): void => {
			r.setHosts([reportedTab(state)]);
			flush();
		};
		const marks = (): Style[] => stylesIn(r.root).filter((s: Style): boolean =>
			s.width == size && s.height == size);
		show(ProgramState.Idle);
		assert marks().length == 0;
		show(ProgramState.Working);
		for (const color of [CHROME_IDLE, CHROME_BUSY]) {
			const ring = sharedMark(ProgramState.Working, color).borderWidth;
			assert marks().some((s: Style): boolean =>
				s.borderColor == color && s.borderWidth == ring);
		}
		assert marks().some((s: Style): boolean =>
			s.transform?.startsWith("rotate(") ?? false);
		assert !mockToString(r.root).includes(SPINNER_FRAMES[0]);
		show(ProgramState.Blocked);
		assert marks().some((s: Style): boolean => s.backgroundColor == CHROME_ALERT);
		assert !mockToString(r.root).includes("Needs you");
		show(ProgramState.Done);
		assert marks().some((s: Style): boolean => s.backgroundColor == CHROME_DONE);
	} finally { r.dispose(); }
}

test "tab labels keep the full title for proportional ellipsis" {
	const r = rig();
	try {
		let only = machine(7, true);
		const title = "renderer-macos-release-with-a-long-task-name";
		only.tabs[0].title = title;
		r.setHosts([only]);
		flush();
		const text = mockToString(r.root);
		assert text.includes(title), text;
	} finally { r.dispose(); }
}

test "close and new tab controls have full height hit targets" {
	const r = rig();
	try {
		const buttons = eventNodes(r.root, "onPointerDown");
		for (const at of [1, 4]) {
			const style = buttons[at].style;
			assert style !== null;
			if (style === null) { continue; }
			const width = style.width;
			assert typeof width === "number" && style.height == width;
			if (typeof width !== "number") { continue; }
			assert width >= CHROME_ICON_SIZE && width <= TAB_HEIGHT, `${width} pt target`;
			assert style.flexShrink == 0;
		}
	} finally { r.dispose(); }
}

test "empty and refused machines expose no fake tabs or machine tab controls" {
	const r = rig();
	try {
		r.setHosts([]);
		flush();
		assert eventNodes(r.root, "onPointerDown").length == 3;
		let refused = machine(7, true);
		refused.live = false;
		refused.state = "refused";
		refused.reason = "authentication failed";
		r.setHosts([refused]);
		flush();
		const pressable = eventNodes(r.root, "onPointerDown");
		assert pressable.length == 3;
		assert mockToString(r.root).includes("authentication failed");
		assert r.commands.length == 0;
		press(pressable[0], 1);
		assert r.commands.length == 1 && r.commands[0].kind == AppCommandKind.StartWindowDrag;
	} finally { r.dispose(); }
}

test "a tab whose pane is zoomed reads its name followed by Z" {
	const r = rig();
	try {
		assert !mockToString(r.root).includes("shell Z");
		let zoomed = machine(7, true);
		zoomed.tabs[0].title = "1";
		zoomed.tabs[0].zoomed = true;
		zoomed.sessions[0].tabs = zoomed.tabs;
		r.setHosts([zoomed]);
		flush();
		const text = mockToString(r.root);
		assert text.includes(">1 Z<") && !text.includes("build Z"), text;
	} finally { r.dispose(); }
}

test "the status bar says whether agent resume is on and how many sessions it keeps" {
	assert resumeText({ on: true, sessions: 2 }) == "Resume on · 2 sessions";
	assert resumeText({ on: true, sessions: 1 }) == "Resume on · 1 session";
	assert resumeText({ on: false, sessions: 3 }) == "Resume off";
}
