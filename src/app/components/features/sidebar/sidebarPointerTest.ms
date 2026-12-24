import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { render } from "../../../../../../neon/src/render/host";
import {
	VoidHost, VoidNode, createVoidHostWith,
} from "../../../../../../neon/src/platform/void/host";
import { View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
import { DevNode } from "../../../../../../neon/src/devtools/driver";
import { Scene2D, textStyle } from "../../../../../../void/src/void2d/node";
import { Truncate, calcTextWidth } from "../../../../../../void/src/void2d/textLayout";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba, trs2d } from "../../../../../../void/src/void2d/types";
import { DEFAULT_FONT } from "../../../../../../void/src/void2d/font";
import { TextRegime, placeLabel } from "../../../../../../void/src/void2d/labelText";
import { textLayout } from "../../../../../../void/src/void2d/render";
import {
	AppCommand, AppCommandKind, HaroSurface, ProgramNeed, ProgramState,
	SIDEBAR_RAIL_WIDTH, SidebarHost, SidebarTab,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import { AVATAR_FONT_SIZE, AVATAR_SIZE } from "./sessionsSection";
import { CAPTION_SIZE, TEXT_SIZE } from "./sectionParts";
import { Sidebar } from "./sidebar";
import { ICON_MONITOR, ICON_SERVER } from "../../ui/marks";

function tab(id: int32, active: boolean): SidebarTab {
	return {
		id: id, session: id, title: "tab", active: active, attention: false,
		panes: [{ id: id, title: "pane", cwd: "", branch: "", focused: active, badge: "", argv: [] }],
	};
}

function machine(): SidebarHost {
	const first = [tab(1, true)];
	const second = [tab(2, false)];
	return {
		id: 7, label: "first", state: "", latency: "", reason: "",
		header: true, shown: true, live: true, tabs: [...first, ...second],
		agents: [], metadataError: "",
		sessions: [
			{ id: 1, name: "alpha", named: true, cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false, active: true, tabs: first },
			{ id: 2, name: "beta", named: true, cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false, active: false, tabs: second },
		],
	};
}

function textNode(n: DevNode, text: string): DevNode | null {
	if (n.tag == "text" && n.text == text) { return n; }
	for (const c of n.children) {
		const found = textNode(c, text);
		if (found !== null) { return found; }
	}
	return null;
}

function visibleLabel(vh: VoidHost, text: string): VoidNode {
	for (const node of vh.tree.nodes) {
		if (node !== null && node.isText && vh.describe(node).text == text) {
			return node;
		}
	}
	throw new Error(`no sidebar label: ${text}`);
}

test "larger sidebar labels still truncate and fit at the rail threshold" {
	registerChromeFont();
	const session = "Session title that needs to truncate in a narrow sidebar";
	const agent = "Agent title that needs to truncate in a narrow sidebar";
	let shown = machine();
	shown.sessions[0].name = session;
	shown.agents = [{
		id: "", pane: 1, session: 1, sessionName: session, repo: "haro",
		title: agent, app: "Pi", state: ProgramState.Idle, need: ProgramNeed.None,
		progress: -1, message: "", focused: true,
	}];
	const [cols, setCols] = createSignal<int32>(20);
	const haro: HaroSurface = { ...mockSurface(), sidebarCols: cols,
		hosts: accessor((): SidebarHost[] => [shown]) };
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const dispose = render(element(<View style={{ flexDirection: "row" }}>
		<Sidebar haro={haro} />
	</View>), vh.host, vh.root);
	try {
		vh.layout(160.0, 400.0, 2.0);
		const sizes: [string, float64][] = [
			["Sessions", CAPTION_SIZE], ["Agents", CAPTION_SIZE], ["first", CAPTION_SIZE],
			[session, TEXT_SIZE], [agent, TEXT_SIZE],
		];
		let sessionRow: float32 = 0;
		let agentRow: float32 = 0;
		for (const [text, size] of sizes) {
			const node = visibleLabel(vh, text);
			assert node.style?.fontSize == size;
			if (text != session && text != agent) { continue; }
			const para = node.para;
			assert para !== null && node.maxLines == 1 && node.ellipsize == Truncate.End;
			if (para === null) { continue; }
			const style = para.textStyle();
			const natural = calcTextWidth(text, style);
			assert natural.ok && style.maxWidth > 0 && style.maxWidth < natural.value;
			const box = vh.describe(node);
			const wrapper = vh.tree.parentOf(node);
			const row = wrapper === null ? null : vh.tree.parentOf(wrapper);
			assert row !== null;
			if (row === null) { continue; }
			const frame = vh.describe(row);
			if (text == agent) { agentRow = frame.h; } else { sessionRow = frame.h; }
			assert Math.abs(box.y + box.h / 2 - frame.y - frame.h / 2) <= 0.5;
		}
		assert agentRow > 0 && sessionRow >= agentRow, `agent row ${agentRow}, session row ${sessionRow}`;
		setCols(12);
		vh.layout(160.0, 400.0, 2.0);
		const compact = vh.snapshot();
		assert textNode(compact, session) === null && textNode(compact, agent) === null;
		const initial = visibleLabel(vh, "S");
		const box = vh.describe(initial);
		assert Math.abs((initial.style?.fontSize ?? 0) - AVATAR_FONT_SIZE) < 0.01;
		assert box.x >= 0 && box.x < SIDEBAR_RAIL_WIDTH;
	} finally { dispose(); }
}

function assertAvatarInkCentred(vh: VoidHost, initial: string, scale: float32): void {
	const node = visibleLabel(vh, initial);
	const avatar = vh.tree.parentOf(node);
	const para = node.para;
	if (avatar === null || para === null) { throw new Error(`missing avatar for ${initial}`); }
	const badge = vh.describe(avatar);
	const label = vh.describe(node);
	para.textLayout();
	const payload = para.scene.payloads[para.id.index];
	const world = trs2d(label.x, label.y, 0.0, 1.0, 1.0);
	const placed = placeLabel(payload, world, scale);
	if (placed.regime != TextRegime.PixelExact || placed.placed.length != 1) {
		throw new Error(`${initial} at ${scale}x: expected one placed glyph`);
	}
	const glyph = placed.placed[0];
	const x = Math.floor(label.x * scale) + glyph.x + glyph.w / 2;
	const y = Math.floor(label.y * scale) + glyph.y + glyph.h / 2;
	const dx = x - (badge.x + badge.w / 2) * scale;
	const dy = y - (badge.y + badge.h / 2) * scale;
	if (badge.w != AVATAR_SIZE || badge.h != AVATAR_SIZE ||
		Math.abs((node.style?.fontSize ?? 0) - AVATAR_FONT_SIZE) >= 0.01) {
		throw new Error(`${initial}: expected ${AVATAR_FONT_SIZE} pt type in a ${AVATAR_SIZE} pt avatar`);
	}
	if (Math.abs(dx) > 1 || Math.abs(dy) > 1) {
		throw new Error(`${initial} at ${scale}x: ink off centre by (${dx}, ${dy}) device pixels`);
	}
}

test "session avatars centre the rendered initial ink in both sidebar widths" {
	registerChromeFont();
	let shown = machine();
	shown.sessions[0].name = "Home";
	shown.sessions[1].name = "June";
	const [cols, setCols] = createSignal<int32>(20);
	const haro: HaroSurface = { ...mockSurface(), sidebarCols: cols,
		hosts: accessor((): SidebarHost[] => [shown]) };
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const dispose = render(element(<View style={{ flexDirection: "row" }}>
		<Sidebar haro={haro} />
	</View>), vh.host, vh.root);
	try {
		for (const width of [20, 12]) {
			setCols(width);
			for (const scale of [1.0 as float32, 2.0 as float32]) {
				vh.layout(160.0, 400.0, scale);
				assertAvatarInkCentred(vh, "H", scale);
				assertAvatarInkCentred(vh, "J", scale);
			}
		}
	} finally { dispose(); }
}

function pressedNames(names: string[]): string {
	registerChromeFont();
	const commands: AppCommand[] = [];
	const haro: HaroSurface = {
		...mockSurface(),
		hosts: accessor((): SidebarHost[] => [machine()]),
		run: (c: AppCommand): void => { commands.push(c); },
	};
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	render(element(<View style={{ flexDirection: "row", flexGrow: 1 }}>
		<Sidebar haro={haro} />
	</View>), vh.host, vh.root);
	flush();
	vh.layout(160.0, 400.0);
	for (const name of names) {
		const label = textNode(vh.snapshot(), name);
		if (label === null) { return `no label ${name}`; }
		const x = label.x + 4.0;
		const y = label.y + label.h / 2.0;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		flush();
	}
	return commands.map((c: AppCommand): string => c.kind == AppCommandKind.SelectSession
		? `select ${c.session.host as int32}:${c.session.session as int32}`
		: c.kind.toString()).join(", ");
}

test "a click on a session's name selects that session through the void host's hit test" {
	const pressed = pressedNames(["beta", "alpha", "beta"]);
	assert pressed == "select 7:2, select 7:1, select 7:2", pressed;
}

test "after a click on a session's name the window's pointer-up gives the keyboard back to the terminal" {
	registerChromeFont();
	const log: string[] = [];
	const haro: HaroSurface = {
		...mockSurface(),
		hosts: accessor((): SidebarHost[] => [machine()]),
		run: (c: AppCommand): void => { log.push("run"); },
	};
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	const held: { grid: ViewHandle | null } = { grid: null };
	render(element(<View style={{ flexDirection: "row", flexGrow: 1 }}
		onPointerUp={(e: NeonEvent): void => { log.push("up"); held.grid?.focus(); }}>
		<Sidebar haro={haro} />
		<View style={{ flexGrow: 1 }} focusable
			ref={(h: ViewHandle): void => { held.grid = h; }}
			onBlur={(e: NeonEvent): void => { log.push("blur"); }}
			onKeyDown={(e: NeonEvent): void => { log.push("key"); }} />
	</View>), vh.host, vh.root);
	flush();
	vh.layout(600.0, 400.0);
	held.grid?.focus();
	flush();
	const label = textNode(vh.snapshot(), "beta");
	assert label !== null;
	if (label === null) { return; }
	vh.pointerDown(label.x + 4.0, label.y + label.h / 2.0, 1);
	vh.pointerUp(label.x + 4.0, label.y + label.h / 2.0, 1);
	flush();
	vh.keyDown(neonEvent("keydown"));
	flush();
	assert log.join(" ") == "run blur up key", log.join(" ");
}

test "a session avatar starts at its machine icon's left edge" {
	registerChromeFont();
	for (const id of [0, 7]) {
		let shown = machine();
		shown.id = id;
		shown.sessions[0].name = "Home";
		const haro: HaroSurface = { ...mockSurface(), hosts: accessor((): SidebarHost[] => [shown]) };
		const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
		const dispose = render(element(<View style={{ flexDirection: "row" }}>
			<Sidebar haro={haro} />
		</View>), vh.host, vh.root);
		try {
			for (const scale of [1.0 as float32, 2.0 as float32]) {
				vh.layout(160.0, 400.0, scale);
				const icon = vh.describe(visibleLabel(vh, id == 0 ? ICON_MONITOR : ICON_SERVER));
				const avatar = vh.tree.parentOf(visibleLabel(vh, "H"));
				if (avatar === null) { throw new Error("no avatar for Home"); }
				const badge = vh.describe(avatar);
				assert badge.x == icon.x && badge.w <= icon.w,
					`host ${id} at ${scale}x: avatar x ${badge.x} w ${badge.w}, machine icon x ${icon.x} w ${icon.w}`;
			}
		} finally { dispose(); }
	}
}
