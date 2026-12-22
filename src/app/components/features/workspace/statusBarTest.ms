import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { Style } from "../../../../../../neon/src/render/style";
import { mockToString, render } from "../../../../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, HaroSurface, ProgramNeed, ProgramState,
	SidebarHost, CHROME_IDLE, ICON_SERVER, ICON_SETTINGS, sidebarPixels,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import {
	glyphButton, machine, points, reportedTab, rig, stylesIn,
	voidHost,
} from "./chromeTestSupport";
import { ICON_GLYPH_RISE, StatusBar, resumeText } from "./statusBar";
import { TabBar } from "./tabBar";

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

test "sidebar footer aligns add machine and settings to the right in both widths" {
	registerChromeFont();
	const [cols, setCols] = createSignal<int32>(20);
	const commands: AppCommand[] = [];
	const haro: HaroSurface = { ...mockSurface(), sidebarCols: cols,
		run: (command: AppCommand): void => { commands.push(command); } };
	const vh = voidHost();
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
			assert settings.x - (add.x + add.w) < add.w,
				"the two buttons sit together";
			assert column.x + column.w - (settings.x + settings.w) < add.x - column.x,
				`${width} columns: the pair leans right in ` +
				`${column.x}..${column.x + column.w}`;
			const buttons = [add, settings];
			const before = commands.length;
			for (const button of buttons) {
				assert button.w == button.h;
				const offCentre = button.y + button.h / 2 - (bar.y + bar.h / 2);
				assert Math.abs(offCentre) <= ICON_GLYPH_RISE;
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

function roundDot(s: Style, fill: string): boolean {
	const side = s.width;
	const radius = s.borderRadius;
	return s.backgroundColor == fill && typeof side === "number" &&
		s.height == side && typeof radius === "number" && radius * 2 == side;
}

test "the status bar sets resume, machine, branch and agents apart as the reference does" {
	const r = rig();
	try {
		const all = stylesIn(r.root);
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
		assert text.includes(">Resume off<") && text.includes(">remote<") &&
			text.includes(">main<") && text.includes(">0 agents<"), text;
		assert text.indexOf(">Resume off<") < text.indexOf(">remote<"), text;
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

test "the status bar says whether agent resume is on and how many sessions it keeps" {
	assert resumeText({ on: true, sessions: 2 }) == "Resume on · 2 sessions";
	assert resumeText({ on: true, sessions: 1 }) == "Resume on · 1 session";
	assert resumeText({ on: false, sessions: 3 }) == "Resume off";
}

test "the bars lay out on a Void host, whose paragraphs hold one font size each" {
	registerChromeFont();
	const vh = voidHost();
	const base = mockSurface();
	const blocked = reportedTab(ProgramState.Blocked);
	const haro: HaroSurface = { ...base,
		hosts: accessor((): SidebarHost[] => [blocked]) };
	const dispose = render(element(<View>
		<TabBar haro={haro} /><StatusBar haro={haro} />
	</View>), vh.host, vh.root);
	try {
		vh.layout(900.0 as float32, 60.0 as float32);
	} finally { dispose(); }
}
