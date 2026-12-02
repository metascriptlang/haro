import { readFile } from "std/fs";
import { Setter, accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { Dispose } from "../../../../../../neon/src/core/types";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode,
	MockNode,
	fireEventWith,
	mockHost,
	mockNode,
	mockToString,
	render,
} from "../../../../../../neon/src/render/host";
import {
	AppCommand,
	AppCommandKind,
	HaroSurface,
	HostId,
	ICON_CHEVRON_DOWN,
	ICON_CHEVRON_RIGHT,
	ICON_MONITOR,
	ICON_SERVER,
	PaneId,
	SidebarAgent,
	SidebarHost,
	SidebarTab,
	ProgramNeed,
	ProgramState,
	SessionId,
	TabId,
	ViewTheme,
} from "../../../../surface/surface";
import { AVATAR_SIZE, Sidebar, SidebarDrag, SidebarEdge } from "./sidebar";
import { memoryStore, mockSurface } from "../../../surfaceTestSupport";

interface Rig {
	root: MockNode;
	commands: AppCommand[];
	setHosts: Setter<SidebarHost[]>;
	setCols: Setter<int32>;
	setTheme: Setter<ViewTheme>;
	dispose: Dispose;
}

function host(id: int32, label: string): SidebarHost {
	const tabs: SidebarTab[] = [{
		id: 1, session: 1, title: "tab", active: id == 7, attention: false,
		panes: [{ id: 1, title: "pane", cwd: "", branch: "", focused: true, badge: "" }],
	}];
	return {
		id: id, label: label, state: "", latency: "", reason: "",
		header: true, shown: id == 7, live: true, tabs: tabs,
		agents: [], metadataError: "",
		sessions: [{ id: 1, name: "Session 1", named: true,
			cwd: "", detail: "", active: true, tabs: tabs }],
	};
}

function withAgent(machine: SidebarHost): SidebarHost {
	return { ...machine, agents: [{
		id: "", pane: 1, session: 1, sessionName: "Session 1", repo: "haro",
		title: "work item", app: "Pi", state: ProgramState.Working,
		need: ProgramNeed.None, progress: -1, message: "", focused: true,
	}] };
}

function rig(): Rig {
	const [hosts, setHosts] = createSignal<SidebarHost[]>([host(7, "first")]);
	const [cols, setCols] = createSignal<int32>(20);
	const [theme, setTheme] = createSignal<ViewTheme>({
		foreground: "#eeeeee", background: "#111111",
		accent: "#aabbcc", dim: "#888888",
	});
	const commands: AppCommand[] = [];
	const haro: HaroSurface = {
		...mockSurface(),
		hosts: hosts,
		sidebarCols: cols,
		theme: theme,
		metrics: {
			fontSize: accessor((): number => 14),
			fontFamily: accessor((): string => "monospace"),
			cellWidth: accessor((): number => 8),
			rowHeight: accessor((): number => 16),
		},
		run: (command: AppCommand): void => { commands.push(command); },
	};
	const root = mockNode("root");
	const dispose = render(
		element(<Sidebar haro={haro} />), mockHost(), root as unknown as HostNode,
	);
	return {
		root: root, commands: commands, setHosts: setHosts,
		setCols: setCols, setTheme: setTheme, dispose: dispose,
	};
}

function rows(root: MockNode): MockNode[] {
	const out: MockNode[] = [];
	for (const event of root.events) {
		if (event.name == "onPointerDown") { out.push(root); }
	}
	for (const child of root.children) {
		for (const row of rows(child)) { out.push(row); }
	}
	return out;
}

function press(row: MockNode, button: int32): void {
	const event = neonEvent("pointerdown");
	event.button = button;
	fireEventWith(row, "onPointerDown", event);
	flush();
}

function glyphSizes(root: MockNode, glyph: string): number[] {
	const out: number[] = [];
	const style = root.style;
	if (style !== null && style.fontFamily == "Haro Icons" && mockToString(root).includes(glyph)) {
		out.push(style.fontSize ?? 0);
	}
	for (const child of root.children) {
		for (const size of glyphSizes(child, glyph)) { out.push(size); }
	}
	return out;
}

test "a folded machine stays folded in the next sidebar that reads the same store" {
	const store = memoryStore();
	const hosts = [host(0, "local"), host(7, "build")];
	const open = (): Rig => {
		const r = rig();
		r.dispose();
		const root = mockNode("root");
		const haro: HaroSurface = { ...mockSurface(), store: store,
			hosts: accessor((): SidebarHost[] => hosts),
			run: (command: AppCommand): void => {} };
		const dispose = render(element(<Sidebar haro={haro} />), mockHost(),
			root as unknown as HostNode);
		return { ...r, root: root, dispose: dispose };
	};
	const first = open();
	try {
		const chevrons = rows(first.root).filter((row: MockNode): boolean =>
			mockToString(row).includes(ICON_CHEVRON_DOWN) && !mockToString(row).includes("Session 1"));
		assert chevrons.length == 2, `${chevrons.length}`;
		press(chevrons[1], 1);
		assert mockToString(first.root).includes(ICON_CHEVRON_RIGHT);
	} finally { first.dispose(); }
	assert store.get("machines.folded") == "@build", store.get("machines.folded") ?? "null";
	const second = open();
	try {
		const text = mockToString(second.root);
		assert text.includes(ICON_CHEVRON_RIGHT) && (text.split(">Session 1<").length - 1) == 1, text;
	} finally { second.dispose(); }
}

test "this computer shows a monitor, a remote machine a server, both smaller than a session's avatar" {
	const r = rig();
	try {
		r.setHosts([host(0, "local"), host(7, "build")]);
		flush();
		const monitors = glyphSizes(r.root, ICON_MONITOR).map((n: number): string => `${n}`);
		const servers = glyphSizes(r.root, ICON_SERVER).map((n: number): string => `${n}`);
		assert monitors.join(",") == "12" && servers.join(",") == "12" && AVATAR_SIZE > 12,
			`${monitors.join(",")} / ${servers.join(",")}`;
	} finally { r.dispose(); }
}

test "each machine heads its Sessions, owns their creation control, and marks sessions with their avatar" {
	const r = rig();
	try {
		let local = host(0, "local");
		local.sessions[0].name = "alpha";
		r.setHosts([local, host(7, "build")]);
		flush();
		const text = mockToString(r.root);
		assert text.includes(">Sessions<") && text.includes(">Agents<"), text;
		assert text.includes("This computer") && text.includes("build"), text;
		assert text.includes("alpha") && !text.includes("New session"), text;
		assert rows(r.root).length == 6;
		const session = rows(r.root).filter((row: MockNode): boolean =>
			mockToString(row).includes(">alpha<"));
		assert session.length == 1 && mockToString(session[0]).includes(">A<") &&
			!mockToString(session[0]).includes(ICON_MONITOR), text;
	} finally { r.dispose(); }
}

test "the shipped sidebar imports only the surface and Neon" {
	const source = readFile("src/app/components/features/sidebar/sidebar.ms");
	assert source.ok;
	if (!source.ok) { return; }
	for (const line of source.value.split("\n")) {
		if (!line.includes(" from ")) { continue; }
		assert line.includes('from "../../../../surface/surface"') ||
			line.includes('from "../../../../../../neon/'), line;
	}
}

test "mounted Agent rows move with the panes and keep their click targets" {
	const r = rig();
	try {
		const h = withAgent(host(7, "first"));
		const a = h.agents[0];
		const b: SidebarAgent = { ...a, pane: 2, repo: "neon" };
		const c: SidebarAgent = { ...a, pane: 3 };
		for (const order of [[a, b, c], [c, a, b]]) {
			r.setHosts([{ ...h, agents: order }]);
			flush();
			const buttons = rows(r.root);
			assert buttons.length == 6;
			for (let i = 0; i < order.length; i++) {
				press(buttons[3 + i], 1);
				const command = r.commands[r.commands.length - 1];
				assert command.kind == AppCommandKind.FocusPane && command.pane.pane == (order[i].pane as PaneId);
			}
		}
	} finally { r.dispose(); }
}

test "every sidebar control runs one typed, host-qualified command" {
	const r = rig();
	try {
		r.setHosts([withAgent(host(7, "first"))]);
		flush();
		const all = rows(r.root);
		assert all.length == 4;
		assert mockToString(all[3]).includes(">work item<"), mockToString(all[3]);
		for (const row of all) {
			press(row, 2);
			press(row, 3);
		}
		assert r.commands.length == 0;
		press(all[2], 1);
		press(all[3], 1);
		press(all[0], 1);
		assert r.commands.length == 3;
		const selected = r.commands[0];
		assert selected.kind == AppCommandKind.SelectSession;
		if (selected.kind == AppCommandKind.SelectSession) {
			assert selected.session.host == (7 as HostId);
			assert selected.session.session == (1 as SessionId);
		}
		const focus = r.commands[1];
		assert focus.kind == AppCommandKind.FocusPane;
		if (focus.kind == AppCommandKind.FocusPane) {
			assert focus.pane.host == (7 as HostId);
			assert focus.pane.pane == (1 as PaneId);
		}
		const created = r.commands[2];
		assert created.kind == AppCommandKind.NewSession;
		if (created.kind == AppCommandKind.NewSession) {
			assert created.name === null;
			const host = created.host;
			assert host !== null;
			if (host !== null) { assert host == (7 as HostId); }
		}
		press(all[1], 1);
		assert r.commands.length == 3;
		assert rows(r.root).length == 3;
	} finally { r.dispose(); }
}

test "sidebar selection pills keep a visible gap without growing row stride" {
	const r = rig();
	try {
		const row = rows(r.root)[2];
		{
			const style = row.style;
			assert style !== null;
			if (style === null) { return; }
			assert style.height == 26;
			assert style.marginBottom == 1;
		}
	} finally { r.dispose(); }
}

test "queries update an already mounted sidebar and equal pane ids stay scoped" {
	const r = rig();
	try {
		assert mockToString(r.root).includes("first");
		r.setHosts([
			withAgent(host(7, "renamed")), withAgent(host(9, "second")),
		]);
		r.setCols(24);
		r.setTheme({
			foreground: "#ffffff", background: "#222222",
			accent: "#123456", dim: "#777777",
		});
		flush();
		const tree = mockToString(r.root);
		assert tree.includes("renamed") && tree.includes("second"), tree;
		assert !tree.includes("first"), tree;
		const style = r.root.children[0].style;
		assert style !== null;
		if (style !== null) {
			assert style.width == 192;
			assert style.backgroundColor == "#222222";
		}
		const all = rows(r.root);
		assert all.length == 8;
		press(all[7], 1);
		const focus = r.commands[0];
		assert focus.kind == AppCommandKind.FocusPane;
		if (focus.kind == AppCommandKind.FocusPane) {
			assert focus.pane.host == (9 as HostId);
			assert focus.pane.pane == (1 as PaneId);
		}
	} finally { r.dispose(); }
}

test "a sidebar narrower than the rail threshold draws session and agent marks that still select" {
	const r = rig();
	try {
		r.setHosts([withAgent(host(7, "first"))]);
		r.setCols(12);
		flush();
		const style = r.root.children[0].style;
		assert style !== null;
		if (style !== null) { assert style.width == 52, `${style.width}`; }
		const tree = mockToString(r.root);
		assert !tree.includes("Sessions") && !tree.includes("Session 1"), tree;
		const all = rows(r.root);
		assert all.length == 2;
		press(all[0], 1);
		press(all[1], 1);
		assert r.commands.length == 2;
		assert r.commands[0].kind == AppCommandKind.SelectSession;
		assert r.commands[1].kind == AppCommandKind.FocusPane;
		r.setCols(20);
		flush();
		assert mockToString(r.root).includes("Sessions");
	} finally { r.dispose(); }
}

function pointer(type: string, x: float64, pressed: boolean): NeonEvent {
	const event = neonEvent(type);
	event.x = x;
	event.button = 1;
	event.pressed = pressed;
	return event;
}

test "dragging the sidebar edge resizes it in whole cells, into the rail and back" {
	const [cols, setCols] = createSignal<int32>(20);
	const commands: AppCommand[] = [];
	const haro: HaroSurface = {
		...mockSurface(),
		sidebarCols: cols,
		run: (command: AppCommand): void => {
			commands.push(command);
			if (command.kind == AppCommandKind.ResizeSidebar) {
				setCols(command.cols);
				flush();
			}
		},
	};
	const [left, setLeft] = createSignal<boolean>(true);
	const drag: SidebarDrag = { held: false, from: 0, width: 0 };
	const root = mockNode("root");
	const dispose = render(element(<SidebarEdge haro={haro} left={left()} drag={drag} />),
		mockHost(), root as unknown as HostNode);
	try {
		const strip = rows(root)[0];
		const style = strip.style;
		assert style !== null;
		if (style !== null) {
			assert style.left == 156 && style.right === null && style.cursor == "col-resize";
		}
		drag.dragged(haro, true, pointer("pointermove", 300, true));
		assert commands.length == 0;
		fireEventWith(strip, "onPointerDown", pointer("pointerdown", 160, true));
		drag.dragged(haro, true, pointer("pointermove", 200, true));
		assert cols() == 25;
		drag.dragged(haro, true, pointer("pointermove", 100, true));
		assert cols() == 13 && commands.length == 2;
		drag.dragged(haro, true, pointer("pointermove", 400, false));
		assert !drag.held && cols() == 13;
		fireEventWith(strip, "onPointerDown", pointer("pointerdown", 52, true));
		drag.dragged(haro, true, pointer("pointermove", 172, true));
		assert cols() == 22;
		drag.held = false;
		setLeft(false);
		flush();
		fireEventWith(strip, "onPointerDown", pointer("pointerdown", 600, true));
		drag.dragged(haro, false, pointer("pointermove", 560, true));
		assert cols() == 27;
	} finally { dispose(); }
}

test "a session avatar is drawn larger than the icon column" {
	const r = rig();
	try {
		const all: string[] = [];
		const walk = (n: MockNode): void => {
			const style = n.style;
			if (style !== null && style.width == AVATAR_SIZE && style.height == AVATAR_SIZE) {
				if (style.borderRadius != 4) { throw new Error("expected a 4 pt session avatar radius"); }
				all.push(mockToString(n));
			}
			for (const child of n.children) { walk(child); }
		};
		walk(r.root);
		assert AVATAR_SIZE > 16 && all.length == 1 && all[0].includes(">S<"), all.join(" ");
	} finally { r.dispose(); }
}
