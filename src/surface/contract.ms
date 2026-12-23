import { Accessor } from "../../../neon/src/core/signal";
import { AppCommand } from "../command/command";
import { KeyEntry } from "../input/bindings";
import { HostPane } from "../workspace/hosted";
import { ClosePrompt, HostDialogView, NoticeView, TabRenameView } from "./dialog";
import { FrameView } from "./frame";
import { AgentFinderView } from "./finder";
import { SidebarHost, ViewTheme } from "./sidebar";

export struct ResumeView {
	on: boolean;
	sessions: int32;
}

export struct WindowView {
	platform: string;
	active: boolean;
}

export struct CursorLook {
	glitch: boolean;
	trail: boolean;
	dust: float64;
}

export struct SettingsView {
	fontFamily: string[];
	fontSize: float64;
	padding: float64;
	foreground: string;
	background: string;
	palette: string[];
	cursor: CursorLook;
	dividerStyle: string;
	dividerColor: string | null;
	focusedDividerColor: string | null;
	paneGap: float64;
	paneTitle: string;
	sidebarPosition: string;
	sidebarVisible: boolean;
	sidebarWidth: int64 | null;
}

// The buttons Haro draws itself where its row covers a title bar the system
// leaves empty: none on macOS, which keeps its own.
export enum TitleButtons {
	None,
	Maximize,
	Restore,
}

export struct TitleStrip {
	height: float64;
	leading: float64;
	buttons: TitleButtons;
}

export struct SurfaceValue<T> {
	value: T;
}

export struct SurfaceMetrics {
	fontSize: number;
	fontFamily: string;
	cellWidth: number;
	rowHeight: number;
}

export interface CellMetrics {
	fontSize: Accessor<number>;
	fontFamily: Accessor<string>;
	cellWidth: Accessor<number>;
	rowHeight: Accessor<number>;
}

export interface ViewStore {
	get: (key: string) => string | null;
	set: (key: string, value: string) => void;
}

export interface HaroSurface {
	store: ViewStore;
	titleBar: Accessor<TitleStrip>;
	hosts: Accessor<SidebarHost[]>;
	sidebarCols: Accessor<int32>;
	sidebarShown: Accessor<boolean>;
	sidebarLeft: Accessor<boolean>;
	metrics: CellMetrics;
	theme: Accessor<ViewTheme>;
	frame: Accessor<FrameView>;
	closePrompt: Accessor<ClosePrompt>;
	hostDialog: Accessor<HostDialogView>;
	tabRename: Accessor<TabRenameView | null>;
	agentFinder: Accessor<AgentFinderView | null>;
	resume: Accessor<ResumeView>;
	window: Accessor<WindowView>;
	keys: Accessor<KeyEntry[]>;
	settings: Accessor<SettingsView>;
	notice: (pane: HostPane) => NoticeView | null;
	paneBackground: (pane: HostPane) => string;
	paneText: (pane: HostPane) => Promise<string | null>;
	run: (command: AppCommand) => void;
}
