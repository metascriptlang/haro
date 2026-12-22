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
	CHROME_ALERT,
	CHROME_BUSY,
	CHROME_DONE,
	CHROME_IDLE,
	CHROME_LIVE,
	HaroSurface,
	HostId,
	ICON_CHEVRON_DOWN,
	ICON_CHEVRON_RIGHT,
	ICON_MONITOR,
	ICON_SERVER,
	ICON_SYNC,
	PaneId,
	SidebarAgent,
	SidebarHost,
	SidebarTab,
	ProgramNeed,
	ProgramState,
	SessionId,
	SIDEBAR_RAIL_WIDTH,
	TabId,
	ViewTheme,
} from "../../../../surface/surface";
import { Sidebar } from "./sidebar";
import { SidebarDrag, SidebarEdge, dragged } from "./sidebarEdge";
import { mockSurface, sharedMark } from "../../../surfaceTestSupport";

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
		panes: [{ id: 1, title: "pane", cwd: "", branch: "", focused: true, badge: "", argv: [] }],
	}];
	return {
		id: id, label: label, state: "", latency: "", reason: "",
		header: true, shown: id == 7, live: true, tabs: tabs,
		agents: [], metadataError: "",
		sessions: [{ id: 1, name: "Session 1", named: true,
			cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false, active: true, tabs: tabs }],
	};
}

function withAgent(
	machine: SidebarHost, state: ProgramState = ProgramState.Working,
	app: string = "Pi",
): SidebarHost {
	return { ...machine, agents: [{
		id: "", pane: 1, session: 1, sessionName: "Session 1", repo: "haro",
		title: "work item", app: app, state: state,
		need: ProgramNeed.None, progress: -1, message: "", focused: true,
	}] };
}

function rig(section?: "sessions" | "agents"): Rig {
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
		element(<Sidebar haro={haro} section={section} />), mockHost(), root as unknown as HostNode,
	);
	return {
		root: root, commands: commands, setHosts: setHosts,
		setCols: setCols, setTheme: setTheme, dispose: dispose,
	};
}

test "sessions and agents can be placed in separate layout blocks" {
	const sessions = rig("sessions");
	const agents = rig("agents");
	try {
		agents.setHosts([withAgent(host(7, "first"))]);
		flush();
		const spaces = mockToString(sessions.root);
		const tasks = mockToString(agents.root);
		assert spaces.includes("Session 1") && !spaces.includes("Agents"), spaces;
		assert tasks.includes("haro") && !tasks.includes("Sessions"), tasks;
	} finally {
		sessions.dispose();
		agents.dispose();
	}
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

function glyphNodes(root: MockNode, glyph: string): MockNode[] {
	const out: MockNode[] = [];
	if (root.style?.fontFamily == "Haro Icons" &&
		mockToString(root).includes(glyph)) { out.push(root); }
	for (const child of root.children) {
		for (const found of glyphNodes(child, glyph)) { out.push(found); }
	}
	return out;
}

function points(v: number | string | null): float64 {
	return typeof v === "number" ? v as float64 : 0;
}

function styled(root: MockNode, keep: (n: MockNode) => boolean): MockNode[] {
	const out: MockNode[] = [];
	if (keep(root)) { out.push(root); }
	for (const child of root.children) {
		for (const found of styled(child, keep)) { out.push(found); }
	}
	return out;
}

test "a machine marks its connection with the Agents' status dot, and its Sessions do not fold" {
	const r = rig();
	try {
		r.setHosts([withAgent(host(7, "first"), ProgramState.Done), { ...host(0, "local"), live: false }]);
		flush();
		const shape = (n: MockNode): string =>
			`${n.style?.width ?? ""}x${n.style?.height ?? ""}r${n.style?.borderRadius ?? ""}`;
		const filled = (color: string): MockNode[] =>
			styled(r.root, (n: MockNode): boolean => n.style?.backgroundColor == color);
		const ringed = styled(r.root, (n: MockNode): boolean => n.style?.borderColor == CHROME_IDLE);
		const agentDot = filled(CHROME_DONE);
		const liveDot = filled(CHROME_LIVE);
		assert agentDot.length == 1 && liveDot.length == 1, `${agentDot.length} ${liveDot.length}`;
		assert shape(liveDot[0]) == shape(agentDot[0]), `${shape(liveDot[0])} != ${shape(agentDot[0])}`;
		assert ringed.length == 1 && `${ringed[0].style?.width ?? ""}` == `${agentDot[0].style?.width ?? ""}`,
			`${ringed.length}`;
		assert glyphNodes(r.root, ICON_CHEVRON_DOWN).length == 0 &&
			glyphNodes(r.root, ICON_CHEVRON_RIGHT).length == 0, mockToString(r.root);
	} finally { r.dispose(); }
}

test "a session's name is set in the Agents' font and size" {
	const r = rig();
	try {
		r.setHosts([withAgent(host(7, "first"))]);
		flush();
		const sized = (n: MockNode): boolean => n.style?.fontSize !== undefined;
		const label = (text: string): MockNode[] => styled(r.root, (n: MockNode): boolean =>
			sized(n) && styled(n, sized).length == 1 && mockToString(n).includes(text));
		const session = label(">Session 1<");
		const agent = label(">work item<");
		assert session.length == 1 && agent.length == 1, `${session.length} ${agent.length}`;
		const look = (n: MockNode): string => `${n.style?.fontFamily ?? ""} ${n.style?.fontSize ?? 0}`;
		assert look(session[0]) == look(agent[0]), `${look(session[0])} != ${look(agent[0])}`;
	} finally { r.dispose(); }
}

test "this computer shows a monitor and a remote machine a server, both drawn smaller than an agent's icon" {
	const r = rig();
	try {
		r.setHosts([host(0, "local"), withAgent(host(7, "build"), ProgramState.Idle, "Claude Code")]);
		flush();
		const agents = glyphNodes(r.root, "\uf500");
		const monitors = glyphNodes(r.root, ICON_MONITOR);
		const servers = glyphNodes(r.root, ICON_SERVER);
		assert agents.length == 1 && monitors.length == 1 && servers.length == 1, mockToString(r.root);
		const agent = agents[0].style?.fontSize ?? 0;
		for (const machine of [monitors[0], servers[0]]) {
			const size = machine.style?.fontSize ?? 0;
			assert size > 0 && size < agent, `machine icon ${size} against agent icon ${agent}`;
		}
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
		assert rows(r.root).length == 4;
		const session = rows(r.root).filter((row: MockNode): boolean =>
			mockToString(row).includes(">alpha<"));
		assert session.length == 1 && mockToString(session[0]).includes(">A<") &&
			!mockToString(session[0]).includes(ICON_MONITOR), text;
	} finally { r.dispose(); }
}

test "the shipped sidebar imports only the surface and Neon" {
	const parts = ["agentsSection", "rows", "sessionsSection", "sidebarEdge", "sidebarRail"];
	const source = readFile("src/app/components/features/sidebar/sidebar.ms");
	assert source.ok;
	if (!source.ok) { return; }
	for (const line of source.value.split("\n")) {
		if (!line.includes(" from ")) { continue; }
		assert line.includes('from "../../../../surface/surface"') ||
			line.includes('from "../../../../../../neon/') ||
			parts.some((part: string): boolean => line.includes(`from "./${part}"`)), line;
	}
}

test "mounted Agent rows move with the panes, gather under their one repository, and keep their click targets" {
	const r = rig();
	try {
		const h = withAgent(host(7, "first"));
		const a = h.agents[0];
		const b: SidebarAgent = { ...a, pane: 2, repo: "neon" };
		const c: SidebarAgent = { ...a, pane: 3 };
		const shown: SidebarAgent[][] = [[a, c, b], [c, a, b]];
		const orders: SidebarAgent[][] = [[a, b, c], [c, b, a]];
		for (let o = 0; o < orders.length; o++) {
			r.setHosts([{ ...h, agents: orders[o] }]);
			flush();
			const buttons = rows(r.root);
			assert buttons.length == 5;
			for (let i = 0; i < shown[o].length; i++) {
				press(buttons[2 + i], 1);
				const command = r.commands[r.commands.length - 1];
				assert command.kind == AppCommandKind.FocusPane && command.pane.pane == (shown[o][i].pane as PaneId);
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
		assert all.length == 3;
		assert mockToString(all[2]).includes(">work item<"), mockToString(all[2]);
		for (const row of all) {
			press(row, 2);
			press(row, 3);
		}
		assert r.commands.length == 0;
		press(all[1], 1);
		press(all[2], 1);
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
	} finally { r.dispose(); }
}

test "an expanded Session row stands as tall as an Agent row, and only Agent rows are rounder" {
	const r = rig();
	try {
		r.setHosts([withAgent(host(7, "first"), ProgramState.Idle)]);
		flush();
		const expanded = rows(r.root);
		assert expanded.length == 3;
		const session = expanded[1].style;
		const agent = expanded[2].style;
		assert session !== null && agent !== null;
		if (session === null || agent === null) { return; }
		assert points(session.height) >= points(agent.height) &&
			(agent.borderRadius ?? 0) > (session.borderRadius ?? 0),
			`agent ${agent.height} r${agent.borderRadius}, session ${session.height} r${session.borderRadius}`;
		assert agent.marginBottom == session.marginBottom && agent.alignItems == "center";
		r.setCols(12);
		flush();
		const compact = rows(r.root);
		assert compact.length == 2;
		for (const row of compact) {
			assert row.style?.height == compact[0].style?.height && row.style?.borderRadius == session.borderRadius;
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
			assert style.width == 24 * 8, `${style.width} for 24 columns of 8 px cells`;
			assert style.backgroundColor == "#222222";
		}
		const all = rows(r.root);
		assert all.length == 6;
		press(all[5], 1);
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
		if (style !== null) { assert style.width == SIDEBAR_RAIL_WIDTH, `${style.width}`; }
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

test "the Pi logo scales down without changing its slot or the Claude logo" {
	const r = rig();
	try {
		r.setHosts([
			withAgent(host(7, "pi"), ProgramState.Idle, "Pi"),
			withAgent(host(9, "claude"), ProgramState.Idle, "Claude Code"),
		]);
		for (const cols of [20, 12]) {
			r.setCols(cols);
			flush();
			const pi = glyphNodes(r.root, "\uf502");
			const claude = glyphNodes(r.root, "\uf500");
			assert pi.length == 1 && claude.length == 1;
			assert pi[0].style?.width == claude[0].style?.width &&
				pi[0].style?.height == claude[0].style?.height;
			const scaled = pi[0].parent?.style?.transform ?? "";
			assert scaled.startsWith("scale(0."), scaled;
			assert claude[0].parent?.style?.transform === null;
		}
	} finally { r.dispose(); }
}

function markOf(root: MockNode, color: string): MockNode | null {
	if (root.style?.borderColor == color || root.style?.backgroundColor == color) {
		return root;
	}
	for (const child of root.children) {
		const found = markOf(child, color);
		if (found !== null) { return found; }
	}
	return null;
}

test "agent rows draw the agents' shared status mark, and working turns half a ring over the idle ring" {
	const ring = sharedMark(ProgramState.Idle, CHROME_IDLE);
	const size = ring.width;
	const r = rig();
	try {
		const state = (value: ProgramState): void => {
			r.setHosts([withAgent(host(7, "first"), value)]);
			flush();
		};
		for (const cols of [20, 12]) {
			r.setCols(cols);
			state(ProgramState.Idle);
			const idle = markOf(r.root, CHROME_IDLE)?.style;
			assert idle?.width == size && idle?.height == size;
			assert idle?.borderWidth == ring.borderWidth;
			state(ProgramState.Working);
			const track = markOf(r.root, CHROME_IDLE);
			assert track?.style?.width == size && track?.style?.height == size,
				"working must keep the idle ring";
			const arc = markOf(r.root, CHROME_BUSY);
			assert arc?.style?.width == size && arc?.style?.height == size;
			assert arc?.style?.borderWidth == idle?.borderWidth;
			const half = arc?.parent?.style?.height ?? null;
			assert 2 * points(half) == points(size), `arc clip ${half} of ${size}`;
			assert arc?.parent?.style?.overflow == "hidden";
			const turn = arc?.parent?.parent;
			assert turn?.parent === track?.parent;
			const angle = turn?.style?.transform;
			const start = performance.now();
			while (turn?.style?.transform == angle &&
				performance.now() - start < 1000) {
				await sleepAsync(10);
				flush();
			}
			assert turn?.style?.transform != angle, "the arc did not rotate";
			state(ProgramState.Done);
			const done = markOf(r.root, CHROME_DONE)?.style;
			const shared = sharedMark(ProgramState.Done, CHROME_DONE);
			assert done?.width == shared.width && done?.height == shared.height;
			assert markOf(r.root, CHROME_BUSY) === null;
		}
	} finally { r.dispose(); }
}

test "Needs you replaces the alert icon when wide and gives way to it on the rail" {
	const r = rig();
	try {
		for (const attention of [ProgramState.Blocked, ProgramState.Error]) {
			r.setHosts([withAgent(host(7, "first"), attention)]);
			for (const cols of [20, 12, 20]) {
				r.setCols(cols);
				flush();
				const alert = markOf(r.root, CHROME_ALERT);
				const hasPill = mockToString(r.root).includes("Needs you");
				if (cols == 20) {
					assert hasPill && alert === null;
				} else {
					const shared = sharedMark(attention, CHROME_ALERT);
					assert !hasPill && alert?.style?.width == shared.width &&
						alert?.style?.height == shared.height;
				}
			}
		}
		r.setHosts([withAgent(host(7, "first"), ProgramState.Idle)]);
		flush();
		assert !mockToString(r.root).includes("Needs you");
		assert markOf(r.root, CHROME_IDLE)?.style?.width == sharedMark(ProgramState.Idle, CHROME_IDLE).width;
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
			assert points(style.left) + points(style.width) / 2 == cols() * haro.metrics.cellWidth() &&
				style.right === null && style.cursor == "col-resize", `strip at ${style.left}`;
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

test "a session avatar sits smaller than the agent icon, with tight corners, in both sidebar widths" {
	const r = rig();
	try {
		r.setHosts([withAgent(host(7, "first"), ProgramState.Idle, "Claude Code")]);
		for (const cols of [20, 12]) {
			r.setCols(cols);
			flush();
			const icons = glyphNodes(r.root, "\uf500");
			assert icons.length == 1;
			const iconSide = icons[0].style?.width ?? null;
			assert typeof iconSide === "number" && icons[0].style?.height == iconSide;
			if (typeof iconSide !== "number") { return; }
			let badges: int32 = 0;
			const walk = (n: MockNode): void => {
				const style = n.style;
				const side = style?.width;
				if (typeof side === "number" && style?.backgroundColor != null && style?.height == side &&
					mockToString(n).includes(">S<")) {
					const radius = style?.borderRadius;
					if (side >= iconSide || typeof radius !== "number" || radius > side / 5) {
						throw new Error(`expected a session avatar under the ${iconSide} pt icon with tight corners, got ${side} pt radius ${style?.borderRadius}`);
					}
					badges += 1;
				}
				for (const child of n.children) { walk(child); }
			};
			walk(r.root);
			assert badges == 1, `${cols} columns: found ${badges} matching badges`;
		}
	} finally { r.dispose(); }
}

function tracked(ahead: int32, behind: int32, syncing: boolean): SidebarHost {
	const machine = host(7, "first");
	return { ...machine, sessions: [{ ...machine.sessions[0], detail: "main",
		upstream: "origin/main", ahead: ahead, behind: behind, syncing: syncing }] };
}

function hoverables(root: MockNode): MockNode[] {
	const out: MockNode[] = [];
	for (const event of root.events) {
		if (event.name == "onPointerEnter") { out.push(root); }
	}
	for (const child of root.children) {
		for (const found of hoverables(child)) { out.push(found); }
	}
	return out;
}

function hover(root: MockNode, inside: boolean): void {
	const row = hoverables(root).find((n: MockNode): boolean => mockToString(n).includes("Session 1"));
	if (row === undefined) { throw new Error(`no hoverable session row in ${mockToString(root)}`); }
	fireEventWith(row, inside ? "onPointerEnter" : "onPointerLeave", neonEvent(inside ? "pointerenter" : "pointerleave"));
	flush();
}

test "a tracked session shows its branch and only the counts that are not zero, and its sync button only under the pointer" {
	const r = rig();
	try {
		r.setHosts([tracked(2, 0, false)]);
		flush();
		const text = mockToString(r.root);
		assert text.includes(">main<") && text.includes("\u{2191}2"), text;
		assert !text.includes("\u{2193}"), text;
		assert glyphNodes(r.root, ICON_SYNC).length == 0;
		hover(r.root, true);
		assert glyphNodes(r.root, ICON_SYNC).length == 1;
		hover(r.root, false);
		assert glyphNodes(r.root, ICON_SYNC).length == 0;
		r.setHosts([tracked(0, 0, false)]);
		flush();
		assert !mockToString(r.root).includes("\u{2191}") && !mockToString(r.root).includes("\u{2193}");
		r.setHosts([host(7, "first")]);
		flush();
		hover(r.root, true);
		assert glyphNodes(r.root, ICON_SYNC).length == 0, "an untracked session offers no sync";
	} finally { r.dispose(); }
}

test "pressing the sync button syncs the session, and a sync spins in its place while the counts stay" {
	const r = rig();
	try {
		r.setHosts([tracked(2, 1, false)]);
		flush();
		hover(r.root, true);
		assert markOf(r.root, CHROME_BUSY) === null;
		const button = rows(r.root).filter((n: MockNode): boolean =>
			glyphNodes(n, ICON_SYNC).length == 1 && !mockToString(n).includes("Session 1"));
		assert button.length == 1, mockToString(r.root);
		press(button[0], 1);
		assert r.commands.length == 1;
		const sync = r.commands[0];
		assert sync.kind == AppCommandKind.SyncSession;
		if (sync.kind == AppCommandKind.SyncSession) {
			assert sync.session.host == (7 as HostId) && sync.session.session == (1 as SessionId);
		}
		r.setHosts([tracked(2, 1, true)]);
		flush();
		hover(r.root, false);
		assert glyphNodes(r.root, ICON_SYNC).length == 0;
		assert markOf(r.root, CHROME_BUSY) !== null, "no spinner while syncing";
		const text = mockToString(r.root);
		assert text.includes("\u{2191}2") && text.includes("\u{2193}1"), text;
	} finally { r.dispose(); }
}
