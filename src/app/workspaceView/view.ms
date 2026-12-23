import { Accessor, Setter } from "../../../../neon/src/core/signal";
import { flush } from "../../../../neon/src/core/runtime";
import { Config, RemoteHost } from "../../config/config";
import { HostId, HostPane } from "../../workspace/hosted";
import { TurnChime } from "../../workspace/turnChime";
import { WorkspaceCommand, focusedPane } from "../../workspace/workspace";
import { Attached, Dial, ServerLink } from "../../client/link";
import { HostBook } from "../../client/hostBook";
import { HaroLayout } from "../../surface/viewLayout";
import {
	SidebarHost,
	TabRenameView,
	TitleStrip,
	ViewStore,
	ViewTheme,
} from "../../surface/surface";
import { Stats } from "../stats";
import { FrameShot } from "../shot";
import { CellFont } from "../cellFont";
import { PaneLaunch, RunningPane, paneOf } from "../panes";
import {
	ConfigChange,
	Desktop,
	HostEvents,
	KeyHook,
	PaneModel,
	Report,
	ShellHook,
	Timing,
} from "../components/features/terminal/paneModel";
import { FrameLayout } from "../components/features/workspace/frameLayout";
import { FrameLook } from "../components/features/workspace/paneFrame";
import { PaneMenuModel } from "../components/features/workspace/paneMenuModel";
import {
	AgentFinderModel,
} from "../components/features/agents/agentFinderModel";
import { ConfirmModel } from "../components/features/confirm/confirmModel";
import { HostDialogModel } from "../components/features/hosts/hostDialogModel";
import { SidebarModel } from "../components/features/sidebar/sidebarModel";
import { LinkedHost } from "./linkedHost";
import { LayoutTweaksModel } from "./layoutTweaksModel";
import { PaneAreaModel } from "./paneAreaModel";

export interface WindowHost {
	titleBar: () => TitleStrip;
	startWindowDrag: () => void;
	titleBarDoubleClick: () => void;
	minimizeWindow: () => void;
	toggleMaximizeWindow: () => void;
	placeMaximizeButton: (
		x: float64,
		y: float64,
		width: float64,
		height: float64,
	) => void;
	setTitle: (title: string, belled: boolean) => void;
	notify: (title: string, body: string, silent: boolean) => void;
	openLink: (uri: string) => void;
	attention: () => void;
	ring: (file: string | null) => void;
	setBadge: (count: int32) => void;
	setHand: (on: boolean) => void;
	openConfig: () => void;
	reloadConfig: () => void;
	viewCommand: (view: string, command: string) => Result<void, string>;
	quit: () => void;
	wake: () => void;
	report: Report;
	timing: Timing;
	keyHook: KeyHook;
	shellHook: ShellHook;
	events: HostEvents;
	stats: Stats;
	fontFamily: string;
	hostBook: HostBook;
	viewStore: string;
}

export struct HostCommand {
	host: HostId;
	command: WorkspaceCommand;
}

export struct AppHooks {
	popupOpen: () => boolean;
	layoutRoot: () => HaroLayout | null;
	sidebarTakesSpare: () => boolean;
	notify: (title: string, body: string, silent: boolean) => void;
	openLink: (uri: string, at: HostPane) => void;
	shot: FrameShot;
}

export type PaneStarted = (v: WorkspaceView, first: RunningPane) => void;

export struct WorkspaceOptions {
	host: WindowHost;
	config: Config;
	command: string;
	shellScripts: string | null;
	startIn: string | null;
	recording: string | null;
	link: ServerLink | null;
	attached: Attached | null;
	dial: Dial | null;
	label: string;
	started: PaneStarted | null;
}

export interface PaneHooks {
	id: HostPane;
	wake: (() => void) | null;
	menu: ((id: string) => void) | null;
	closeRequest: (() => void) | null;
	config: ((change: ConfigChange) => void) | null;
}

export interface WorkspaceView {
	host: WindowHost;
	config: Accessor<Config>;
	setConfig: Setter<Config>;
	launch: PaneLaunch;
	hosts: LinkedHost[];
	issuedHosts: int32;
	desktopFor: (v: WorkspaceView, at: HostPane) => Desktop;
	lookingAt: HostPane | null;
	shown: Accessor<HostId>;
	setShown: Setter<HostId>;
	pendingShow: HostId | null;
	begun: boolean;
	font: CellFont;
	confirm: ConfirmModel;
	hostDialog: HostDialogModel;
	paneMenu: PaneMenuModel;
	tabRename: Accessor<TabRenameView | null>;
	setTabRename: Setter<TabRenameView | null>;
	agentFinder: AgentFinderModel;
	app: AppHooks;
	layoutTweaks: LayoutTweaksModel;
	kept: RemoteHost[];
	store: ViewStore;
	layout: Accessor<FrameLayout>;
	setLayout: Setter<FrameLayout>;
	tabs: Accessor<SidebarHost[]>;
	setTabs: Setter<SidebarHost[]>;
	sidebar: SidebarModel;
	look: Accessor<FrameLook>;
	theme: Accessor<ViewTheme>;
	inset: Accessor<float64>;
	area: PaneAreaModel;
	hooks: PaneHooks[];
	chime: TurnChime;
	closing: HostCommand | null;
	quitting: boolean;
	started: PaneStarted | null;
	attached: Attached | null;
}

export function primary(this v: WorkspaceView): LinkedHost {
	return v.hosts[0];
}

export function hostOf(this v: WorkspaceView, id: HostId): LinkedHost | null {
	return v.hosts.find((h: LinkedHost): boolean => h.id == id);
}

export function shownHost(this v: WorkspaceView): LinkedHost {
	return v.hostOf(v.shown()) ?? v.primary();
}

export function isShown(this v: WorkspaceView, h: LinkedHost): boolean {
	return h.id == v.shown();
}

export function isPendingShow(this v: WorkspaceView, h: LinkedHost): boolean {
	const pending = v.pendingShow;
	return pending !== null && pending == h.id;
}

export function show(this v: WorkspaceView, id: HostId): void {
	v.setShown(id);
	flush();
}

export function paneAt(
	this v: WorkspaceView,
	id: HostPane,
): RunningPane | null {
	return v.hostOf(id.host)?.panes.paneOf(id.pane) ?? null;
}

export function focusedAt(this v: WorkspaceView): HostPane | null {
	const h = v.shownHost();
	const id = h.w.focusedPane();
	if (id === null) { return null; }
	return { host: h.id, pane: id };
}

export function focusedModel(this v: WorkspaceView): PaneModel | null {
	const id = v.focusedAt();
	if (id === null) { return null; }
	return v.paneAt(id)?.model ?? null;
}
