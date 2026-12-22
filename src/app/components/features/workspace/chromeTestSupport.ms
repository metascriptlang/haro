import { Setter, accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { Dispose } from "../../../../../../neon/src/core/types";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { Style } from "../../../../../../neon/src/render/style";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, MockNode, fireEventWith, mockHost, mockNode, render,
} from "../../../../../../neon/src/render/host";
import {
	VoidHost, VoidNode, createVoidHostWith,
} from "../../../../../../neon/src/platform/void/host";
import { Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../../void/src/void2d/types";
import { DEFAULT_FONT } from "../../../../../../void/src/void2d/font";
import {
	AppCommand, HaroSurface, ProgramNeed, ProgramState, SidebarHost, SidebarTab,
	TabRenameView,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { StatusBar } from "./statusBar";
import { TabBar } from "./tabBar";

export function machine(id: int32, shown: boolean): SidebarHost {
	const tabs: SidebarTab[] = [
		{ id: 1, session: 1, title: "shell", active: shown,
			attention: false, panes: [{ id: 1, title: "shell",
				cwd: "~/project", branch: "main", focused: true, badge: "",
				argv: [] }] },
		{ id: 2, session: 1, title: "build", active: false,
			attention: true, panes: [{ id: 2, title: "build",
				cwd: "", branch: "", focused: false, badge: "", argv: [] }] },
	];
	return {
		id: id, label: id == 0 ? "local" : "remote", shown: shown,
		state: "", latency: "", reason: "", header: true, live: true,
		tabs: tabs,
		sessions: [{ id: 1, name: "Work", named: true,
			cwd: "", detail: "", upstream: "", ahead: 0, behind: 0, syncing: false,
			active: true, tabs: tabs }],
		agents: [], metadataError: "",
	};
}

export function reportedTab(state: ProgramState): SidebarHost {
	let shown = machine(7, true);
	shown.agents = [{
		id: "", pane: 1, session: 1, sessionName: "Work", repo: "", title: "task",
		app: "Pi", state: state, need: ProgramNeed.None,
		progress: -1, message: "", focused: true,
	}];
	return shown;
}

export interface Rig {
	root: MockNode;
	commands: AppCommand[];
	setHosts: Setter<SidebarHost[]>;
	setRename: Setter<TabRenameView | null>;
	dispose: Dispose;
}

export function rig(): Rig {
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

export function stylesIn(root: MockNode): Style[] {
	const out: Style[] = root.style === null ? [] : [root.style as Style];
	for (const child of root.children) {
		for (const style of stylesIn(child)) { out.push(style); }
	}
	return out;
}

export function points(v: number | string | null): float64 {
	return typeof v === "number" ? v as float64 : 0;
}

export function press(node: MockNode, button: int32): void {
	const e = neonEvent("pointerdown");
	e.button = button;
	fireEventWith(node, "onPointerDown", e);
	flush();
}

export function voidHost(): VoidHost {
	const scene = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	return createVoidHostWith(scene, DEFAULT_FONT);
}

export function glyphButton(vh: VoidHost, glyph: string): VoidNode {
	for (const node of vh.tree.nodes) {
		if (node === null || !node.isText ||
			vh.describe(node).text != glyph) { continue; }
		const button = vh.tree.parentOf(node);
		if (button !== null) { return button; }
	}
	throw new Error(`no control draws ${glyph}`);
}
