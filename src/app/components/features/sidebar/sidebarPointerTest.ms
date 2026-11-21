import { accessor } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { render } from "../../../../../../neon/src/render/host";
import { createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
import { View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
import { DevNode } from "../../../../../../neon/src/devtools/driver";
import { Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../../void/src/void2d/types";
import { DEFAULT_FONT } from "../../../../../../void/src/void2d/font";
import {
	AppCommand, AppCommandKind, HaroSurface, SidebarHost, SidebarTab,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import { Sidebar } from "./sidebar";

function tab(id: int32, active: boolean): SidebarTab {
	return {
		id: id, session: id, title: "tab", active: active, attention: false,
		panes: [{ id: id, title: "pane", cwd: "", branch: "", focused: active, badge: "" }],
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
			{ id: 1, name: "alpha", named: true, cwd: "", detail: "", active: true, tabs: first },
			{ id: 2, name: "beta", named: true, cwd: "", detail: "", active: false, tabs: second },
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
