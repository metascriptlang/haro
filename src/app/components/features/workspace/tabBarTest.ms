import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { Style } from "../../../../../../neon/src/render/style";
import { neonEvent } from "../../../../../../neon/src/render/event";
import { fireEventWith, mockToString, render } from "../../../../../../neon/src/render/host";
import { VoidNode } from "../../../../../../neon/src/platform/void/host";
import { NodeRef } from "../../../../../../void/src/void2d/node";
import { trs2d, vec2 } from "../../../../../../void/src/void2d/types";
import { TextRegime, placeLabel } from "../../../../../../void/src/void2d/labelText";
import { textLayout } from "../../../../../../void/src/void2d/render";
import {
	AppCommandKind, HaroSurface, HostId, ProgramState, SidebarHost, TabId,
	TitleButtons, TitleStrip, CHROME_ALERT, CHROME_BUSY, CHROME_DONE, CHROME_HAIRLINE,
	CHROME_ICON_SIZE, CHROME_IDLE, CHROME_SELECTED, ICON_CLOSE,
	ICON_PANEL_LEFT, ICON_PLUS, SPINNER_FRAMES,
} from "../../../../surface/surface";
import { CHROME_FONT_FAMILY, ICON_FONT_FAMILY } from "../../../theme";
import {
	eventNodes, mockSurface, sharedMark,
} from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import {
	glyphButton, machine, points, press, reportedTab, rig, stylesIn,
	voidHost,
} from "./chromeTestSupport";
import { TAB_HEIGHT, TAB_RADIUS } from "./tab";
import { TabBar } from "./tabBar";
import { TopBar } from "./topBar";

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
		const all = stylesIn(r.root);
		const background = mockSurface().theme().background;
		assert all.some((s: Style): boolean => s.backgroundColor == background);
		const labels = all.filter((s: Style): boolean => s.fontFamily !== null);
		assert labels.length > 0;
		for (const label of labels) {
			const family = label.fontFamily;
			assert family == CHROME_FONT_FAMILY || family == ICON_FONT_FAMILY,
				`${family}`;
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
			s.height == TAB_HEIGHT && points(s.paddingTop) > 0 &&
			s.paddingTop == s.paddingBottom);
		const text = mockToString(r.root);
		assert text.includes('numberOfLines="1" ellipsizeMode="tail"');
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
		assert marks().some((s: Style): boolean =>
			s.backgroundColor == CHROME_ALERT);
		assert !mockToString(r.root).includes("Needs you");
		show(ProgramState.Done);
		assert marks().some((s: Style): boolean =>
			s.backgroundColor == CHROME_DONE);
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
			assert width >= CHROME_ICON_SIZE && width <= TAB_HEIGHT,
				`${width} pt target`;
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
		assert r.commands.length == 1 &&
			r.commands[0].kind == AppCommandKind.StartWindowDrag;
	} finally { r.dispose(); }
}

test "tab pills and their status marks stay centred as the bar resizes" {
	registerChromeFont();
	const [strip, setStrip] = createSignal<TitleStrip>(
		{ height: 32, leading: 69, buttons: TitleButtons.None },
	);
	const working = reportedTab(ProgramState.Working);
	const haro: HaroSurface = { ...mockSurface(), titleBar: strip,
		hosts: accessor((): SidebarHost[] => [working]) };
	const vh = voidHost();
	const dispose = render(element(<View><TopBar haro={haro} /></View>),
		vh.host, vh.root);
	try {
		for (const height of [32, 60, 39]) {
			setStrip({
				height: height, leading: 69, buttons: TitleButtons.None,
			});
			flush();
			vh.layout(900.0, 100.0, 2.0);
			const controls: VoidNode[] = [
				glyphButton(vh, ICON_PANEL_LEFT), glyphButton(vh, ICON_CLOSE),
				glyphButton(vh, ICON_PLUS),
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
				if (control.style?.borderRadius == TAB_RADIUS) {
					assert box.h == TAB_HEIGHT;
				}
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
	const vh = voidHost();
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
				const pill = vh.tree.nodes.find(n =>
					n?.style?.borderRadius == TAB_RADIUS);
				assert node !== null && node.para !== null && pill !== null;
				if (title == long) {
					assert node.para.textLayout().glyphs.length < long.length;
				}
				const box = vh.describe(pill);
				const dy = inkMidY(node.para, scale) - (box.y + box.h / 2) * scale;
				assert Math.abs(dy) <= 1,
					`${title} at ${scale}x: ink offset ${dy} device px`;
			}
		}
	} finally { dispose(); }
}
