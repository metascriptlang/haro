import { readFile } from "std/fs";
import { Setter, accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { Dispose } from "../../../../../../neon/src/core/types";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { neonEvent } from "../../../../../../neon/src/render/event";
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
	PaneId,
	SidebarHost,
	TabId,
	ViewTheme,
} from "../../../../surface/surface";
import { Sidebar } from "./sidebar";
import { mockSurface } from "../../../surfaceTestSupport";

interface Rig {
	root: MockNode;
	commands: AppCommand[];
	setHosts: Setter<SidebarHost[]>;
	setCols: Setter<int32>;
	setTheme: Setter<ViewTheme>;
	dispose: Dispose;
}

function host(id: int32, label: string): SidebarHost {
	return {
		id: id, label: label, state: "", latency: "", reason: "",
		header: true, live: true,
		tabs: [{
			id: 1, title: "tab", active: true, attention: false,
			panes: [{ id: 1, title: "pane", cwd: "", focused: true, badge: "" }],
		}],
	};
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

test "host, tab and pane presses run typed commands with the host included" {
	const r = rig();
	try {
		const all = rows(r.root);
		assert all.length == 3;
		for (const row of all) { press(row, 1); }
		press(all[2], 3);
		assert r.commands.length == 4;
		const newTab = r.commands[0];
		assert newTab.kind == AppCommandKind.NewTab;
		if (newTab.kind == AppCommandKind.NewTab) {
			const host = newTab.host;
			assert host !== null;
			if (host !== null) { assert host == (7 as HostId); }
		}
		const tab = r.commands[1];
		assert tab.kind == AppCommandKind.SelectTab;
		if (tab.kind == AppCommandKind.SelectTab) {
			assert tab.tab.host == (7 as HostId);
			assert tab.tab.tab == (1 as TabId);
		}
		const focus = r.commands[2];
		assert focus.kind == AppCommandKind.FocusPane;
		if (focus.kind == AppCommandKind.FocusPane) {
			assert focus.pane.host == (7 as HostId);
			assert focus.pane.pane == (1 as PaneId);
		}
		const close = r.commands[3];
		assert close.kind == AppCommandKind.ClosePane;
		if (close.kind == AppCommandKind.ClosePane) {
			const at = close.pane;
			assert at !== null;
			if (at !== null) {
				assert at.host == (7 as HostId);
				assert at.pane == (1 as PaneId);
			}
		}
		for (const row of all) { press(row, 2); }
		press(all[0], 3);
		press(all[1], 3);
		assert r.commands.length == 4;
	} finally { r.dispose(); }
}

test "queries update an already mounted sidebar and equal pane ids stay scoped" {
	const r = rig();
	try {
		assert mockToString(r.root).includes("first");
		r.setHosts([host(7, "renamed"), host(9, "second")]);
		r.setCols(12);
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
			assert style.width == 96;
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
