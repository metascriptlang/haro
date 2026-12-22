import { Accessor, Setter } from "../../../../neon/src/core/signal";
import { flush } from "../../../../neon/src/core/runtime";
import { Config, RemoteHost } from "../../config/config";
import { HostId, HostPane } from "../../workspace/hosted";
import { WorkspaceCommand, focusedPane } from "../../workspace/workspace";
import { Attached } from "../../client/link";
import { HostBook } from "../../client/hostBook";
import { HaroLayout, LayoutTweak } from "../../surface/viewLayout";
import {
	AgentFinderView,
	SidebarHost,
	TabRenameView,
	TitleStrip,
	ViewStore,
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
import { PaneMenuTarget } from "../components/features/workspace/paneMenu";
import { ConfirmModel } from "../components/features/confirm/confirmModel";
import { HostDialogModel } from "../components/features/hosts/hostDialogModel";
import { LinkedHost } from "./linkedHost";
import { Chrome } from "./look";

export interface WindowHost {
	titleBar: () => TitleStrip;
	startWindowDrag: () => void;
	titleBarDoubleClick: () => void;
	setTitle: (title: string, belled: boolean) => void;
	notify: (title: string, body: string) => void;
	openLink: (uri: string) => void;
	attention: () => void;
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
	paneMenu: Accessor<PaneMenuTarget | null>;
	setPaneMenu: Setter<PaneMenuTarget | null>;
	tabRename: Accessor<TabRenameView | null>;
	setTabRename: Setter<TabRenameView | null>;
	agentFinder: Accessor<AgentFinderView | null>;
	setAgentFinder: Setter<AgentFinderView | null>;
	guestPopupOpen: () => boolean;
	layoutRoot: () => HaroLayout | null;
	sidebarTakesSpare: () => boolean;
	shot: FrameShot;
	layoutTweaks: Accessor<LayoutTweak[]>;
	setLayoutTweaks: Setter<LayoutTweak[]>;
	notify: (title: string, body: string) => void;
	openLink: (uri: string, at: HostPane) => void;
	kept: RemoteHost[];
	store: ViewStore;
	layout: Accessor<FrameLayout>;
	setLayout: Setter<FrameLayout>;
	tabs: Accessor<SidebarHost[]>;
	setTabs: Setter<SidebarHost[]>;
	sidebarShown: Accessor<boolean>;
	setSidebarWanted: Setter<boolean>;
	setSidebarToggled: Setter<boolean | null>;
	look: Accessor<FrameLook>;
	setLook: Setter<FrameLook>;
	chrome: Accessor<Chrome>;
	setChrome: Setter<Chrome>;
	inset: Accessor<number>;
	setInset: Setter<number>;
	areaWidth: number;
	areaHeight: number;
	spare: Accessor<number>;
	setSpare: Setter<number>;
	spareMeasured: number;
	cols: int32;
	rows: int32;
	refitAll: boolean;
	hooks: PaneHooks[];
	closing: HostCommand | null;
	keepsEnded: boolean;
	quitting: boolean;
	started: (first: RunningPane) => void;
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
