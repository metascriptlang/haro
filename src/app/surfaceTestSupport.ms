import { accessor } from "../../../neon/src/core/signal";
import { element } from "../../../neon/src/macros/ui/element";
import { Style } from "../../../neon/src/render/style";
import { KeyEntry } from "../input/bindings";
import { keyList } from "../input/keymap";
import { HostNode, MockNode, mockHost, mockNode, mockToString, render } from "../../../neon/src/render/host";
import {
	AgentFinderView, AgentStatus, ResumeView, AppCommand, ClosePrompt, HaroSurface, HostAsk, HostDialogView,
	FrameView, HostId, HostPane, NoticeView, PaneId, ProgramState, SidebarHost,
	SettingsView, TabRenameView, TitleButtons, TitleStrip, ViewStore, ViewTheme, WindowView, DEFAULT_FRAME_LOOK,
} from "../surface/surface";

export function memoryStore(): ViewStore {
	const keys: string[] = [];
	const values: string[] = [];
	return {
		get: (key: string): string | null => {
			const at = keys.indexOf(key);
			return at < 0 ? null : values[at];
		},
		set: (key: string, value: string): void => {
			const at = keys.indexOf(key);
			if (at < 0) { keys.push(key); values.push(value); } else { values[at] = value; }
		},
	};
}

export function mockSurface(): HaroSurface {
	return {
		store: memoryStore(),
		titleBar: accessor((): TitleStrip => ({
			height: 0, leading: 0, buttons: TitleButtons.None,
		})),
		hosts: accessor((): SidebarHost[] => []),
		sidebarCols: accessor((): int32 => 20),
		sidebarLeft: accessor((): boolean => true),
		sidebarShown: accessor((): boolean => true),
		metrics: {
			fontSize: accessor((): number => 14),
			fontFamily: accessor((): string => "monospace"),
			cellWidth: accessor((): number => 8),
			rowHeight: accessor((): number => 16),
		},
		theme: accessor((): ViewTheme => ({
			foreground: "#cccccc", background: "#111111", accent: "#5fafd7", dim: "#888888",
		})),
		frame: accessor((): FrameView => ({
			host: 0 as HostId, inset: 0, look: DEFAULT_FRAME_LOOK,
			layout: {
				cols: 0, rows: 0, divider: { cols: 1, rows: 1 }, focused: 0 as PaneId, zoomed: false,
				panes: [], lines: [], segments: [], titles: [],
			},
		})),
		closePrompt: accessor((): ClosePrompt => ({ visible: false, cols: 16, lines: [] })),
		hostDialog: accessor((): HostDialogView => ({
			ask: HostAsk.Closed, choices: [], picked: 0, error: "", label: "", address: "",
		})),
		tabRename: accessor((): TabRenameView | null => null),
		agentFinder: accessor((): AgentFinderView | null => null),
		resume: accessor((): ResumeView => ({ on: false, sessions: 0 })),
		window: accessor((): WindowView => ({ platform: "darwin", active: true })),
		keys: accessor((): KeyEntry[] => keyList([])),
		settings: accessor((): SettingsView => ({
			fontFamily: ["Operator Mono"], fontSize: 13, padding: 4, foreground: "#cccccc", background: "#111111",
			palette: ["#000000", "#ff0000"], cursor: { glitch: true, trail: true, dust: 1 }, dividerStyle: "cell",
			dividerColor: null, focusedDividerColor: "#5fafd7", paneGap: 0, paneTitle: "border",
			sidebarPosition: "left", sidebarVisible: true, sidebarWidth: 22,
		})),
		notice: (at: HostPane): NoticeView | null => null,
		paneBackground: (at: HostPane): string => "#101010",
		paneText: async (at: HostPane): Promise<string | null> => null,
		run: (command: AppCommand): void => {
			throw new Error(`unexpected command ${command.kind.toString()}`);
		},
	};
}

export function eventNodes(root: MockNode, name: string): MockNode[] {
	const out: MockNode[] = [];
	if (root.events.some((e): boolean => e.name == name)) { out.push(root); }
	for (const child of root.children) {
		for (const node of eventNodes(child, name)) { out.push(node); }
	}
	return out;
}

export function namedButton(root: MockNode, label: string): MockNode {
	for (const node of eventNodes(root, "onPress")) {
		if (mockToString(node).includes(`>${label}<`)) { return node; }
	}
	throw new Error(`button ${label} is missing: ${mockToString(root)}`);
}

export function sharedMark(state: ProgramState, color: string): Style {
	const root = mockNode("root");
	const dispose = render(element(<AgentStatus state={state} showLabel={false} />),
		mockHost(), root as unknown as HostNode);
	try {
		const pending: MockNode[] = [root];
		while (pending.length > 0) {
			const node = pending.pop() as MockNode;
			const s = node.style;
			if (s !== null && (s.borderColor == color || s.backgroundColor == color)) { return s; }
			for (const child of node.children) { pending.push(child); }
		}
		throw new Error(`the agents' ${state.toString()} mark draws no ${color}`);
	} finally { dispose(); }
}
