import { PaneMenuTarget } from "./components/features/workspace/paneMenu";
import { FrameShot, notDrawnYet } from "./shot";
import { Accessor, Setter, accessor, createSignal } from "../../../neon/src/core/signal";
import { HaroLayout, LayoutTweak, hideLayoutNode, resizeLayoutNode, selectLayoutChild } from "../surface/viewLayout";
import { flush } from "../../../neon/src/core/runtime";
import { createEffect } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { NeonEvent } from "../../../neon/src/render/event";
import { PixelRatio } from "../../../neon/src/api/pixelRatio";
import {
	Config,
	DividerStyle as ConfigDivider,
	PaneCwd,
	dividerCellsOf,
	MAX_SIDEBAR_WIDTH,
	PaneTitle,
	RemoteHost,
	SidebarSide,
} from "../config/config";
import { Action, KeyEntry } from "../input/bindings";
import { keyList } from "../input/keymap";
import { AppCommand, AppCommandKind, commandOf, viewCommandNamed } from "../command/command";
import { Rgb, ScrollReport } from "../vt/vt";
import { SelectOp, SelectRequest } from "../select/select";
import { chromeBackground } from "./theme";
import { vtBuild } from "../vt/snapshot";
import { gridSize } from "../grid/size";
import { TermError } from "../controller/term";
import { closed } from "../controller/shell";
import { predicts } from "../controller/predict";
import { Axis, DividerCells, Pane, PaneId, panes } from "../workspace/tree";
import { HostId, HostPane, HostSession, HostTab } from "../workspace/hosted";
import { homeDir } from "std/os";
import { platform } from "std/process";
import { useAppState } from "../../../neon/src/api/appState";
import {
	Message, MessageKind, countsSeenTurns, splitsBefore, swapsPanes, tracksUpstream,
} from "../server/protocol";
import { programName } from "../server/agents";
import { Attached, Dial, DialError, Failure, ServerLink, linkTo } from "../client/link";
import { destinationOf } from "../client/destination";
import { Feed, add } from "../client/feeds";
import { HostBook, readKept, writeKept } from "../client/hostBook";
import { openViewStore } from "./viewStore";
import { openable, refusalText } from "../term/link";
import { Layout, screenParts } from "../client/wire";
import { PaneContext, copied } from "../workspace/paneContext";
import {
	ContextWatch, create, looked, refresh,
} from "../controller/context";
import {
	appLabel, firstContext, sessionDetail, sessionLabel, sidebarAgents, tabLabel,
} from "./navigation";
import { Alert, alertsOf, visibleText } from "../workspace/attention";
import { paneLabel, programOf, takesPaneKeys } from "./programs";
import { ProgramState, appOf } from "../vt/programStatus";
import {
	CommandKind,
	Direction,
	EventKind,
	Session,
	Tab,
	Workspace,
	WorkspaceCommand,
	WorkspaceError,
	WorkspaceEvent,
	activeSession,
	activeTab,
	apply,
	create,
	focusedPane,
	layout,
	openSides,
	sessionWith,
	sessionTabs,
	tabWith,
} from "../workspace/workspace";
import { hexOf } from "./colorText";
import { Stats, noteWake } from "./stats";
import { CellFont, measured, open, reconfigured, stepped } from "./cellFont";
import {
	NewPaneCwd,
	PaneHost,
	PaneLaunch,
	Panes,
	RunningPane,
	apply as applyEvent,
	foregroundIsShell,
	open,
	paneOf,
	refit,
	reportedCwd,
} from "./panes";
import {
	ConfigChange,
	ConfigOutcome,
	Desktop,
	HostEvents,
	KeyHook,
	PaneModel,
	Report,
	ShellHook,
	Timing,
	notify,
} from "./components/features/terminal/paneModel";
import {
	perform,
	select,
	typeText,
} from "./components/features/terminal/paneActions";
import { placeCursor } from "./components/features/terminal/paneLayout";
import {
	DividerStyle,
	FrameLayout,
	frameOf,
	frameLayoutView,
} from "./components/features/workspace/frameLayout";
import {
	DEFAULT_FRAME_LOOK,
	FrameLook,
} from "./components/features/workspace/paneFrame";
import {
	AgentFinderView, ResumeView,
	ClosePrompt,
	FrameView,
	HaroSurface, TitleStrip, ViewStore, WindowView,
	HostDialogView,
	TabRenameView,
	NoticeView,
	SidebarHost,
	PaneScroll,
	SidebarPane,
	SidebarSession,
	SidebarTab,
	ViewTheme,
} from "../surface/surface";
import { focusedAgentAt, foundAgents, foundSessions, nextDoneAgent } from "../surface/finder";
import {
	CloseAsk,
	Closing,
	ConfirmModel,
	ask,
	closeNeedsConfirm,
	closePrompt,
	dismiss,
	open,
} from "./components/features/confirm/confirmModel";
import {
	HostAsk,
	HostChoice,
	HostDialogModel,
	askAdd,
	askForget,
	askPick,
	hostDialogView,
	open,
	shut,
	steppedPick,
	visible,
} from "./components/features/hosts/hostDialogModel";
import { dismissNotice, noticeView } from "./components/features/notice/noticeModel";

const START_COLS: int32 = 80;
const START_ROWS: int32 = 24;
const DIVIDER_GREY = 239;
const BRIGHT_BLACK = 8;
const DIM_FALLBACK = "#7a7a7a";
const ATTACH_TIMEOUT_MS: int32 = 5000;
const FIRST_RETRY_MS: int32 = 1000;
const LAST_RETRY_MS: int32 = 30000;
export const MAX_HELD_INPUT_BYTES: int64 = 1048576;
const LOCAL_LABEL = "local";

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

export struct Chrome {
	background: string;
	foreground: string;
	accent: string;
	dim: string;
	sidebarCols: int32;
	sidebarLeft: boolean;
}

export enum LinkState {
	InProcess,
	Connecting,
	Uploading,
	Connected,
	Unkept,
	Offline,
	Refused,
}

export interface LinkedHost {
	id: HostId;
	label: string;
	dial: Dial | null;
	inProcess: boolean;
	link: ServerLink | null;
	w: Workspace;
	contexts: PaneContext[];
	watches: ContextWatch[];
	panes: Panes;
	state: LinkState;
	reason: string;
	failures: int32;
	retry: number | null;
	dialing: boolean;
	queue: WorkspaceCommand[];
	draining: boolean;
	inbox: Message[];
	receiving: boolean;
	lostWhy: string | null;
	rttMs: float64 | null;
	predicting: boolean;
	paused: boolean;
	held: HeldInput[];
	heldBytes: int64;
}

struct HeldInput {
	pane: PaneId;
	bytes: Vec<uint8>;
}

struct HostCommand {
	host: HostId;
	command: WorkspaceCommand;
}

interface PaneHooks {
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

function paletteHex(c: Config, index: int32, fallback: string): string {
	return index < c.palette.length ? c.palette[index].hexOf() : fallback;
}

function colourOr(
	given: Rgb | null,
	c: Config,
	index: int32,
	fallback: string,
): string {
	return given !== null ? given.hexOf() : paletteHex(c, index, fallback);
}

export function lookOf(c: Config): FrameLook {
	return {
		style: match (c.dividerStyle) {
			ConfigDivider.Cell => DividerStyle.Cell,
			ConfigDivider.Line => DividerStyle.Line,
		},
		gapPixels: c.paneGap,
		divider: colourOr(
			c.dividerColor,
			c,
			DIVIDER_GREY,
			DEFAULT_FRAME_LOOK.divider,
		),
		focusedDivider: c.focusedDividerColor?.hexOf() ?? DEFAULT_FRAME_LOOK.focusedDivider,
		headers: c.paneTitle == PaneTitle.Border,
	};
}

function chromeOf(c: Config): Chrome {
	const look = lookOf(c);
	return {
		background: chromeBackground(c.background),
		foreground: c.foreground.hexOf(),
		accent: look.focusedDivider,
		dim: paletteHex(c, BRIGHT_BLACK, DIM_FALLBACK),
		sidebarCols: c.sidebarWidth as int32,
		sidebarLeft: c.sidebarPosition == SidebarSide.Left,
	};
}

function newPaneCwdOf(c: Config): NewPaneCwd {
	return match (c.newPaneCwd) {
		PaneCwd.Focused => NewPaneCwd.Origin,
		PaneCwd.Start => NewPaneCwd.Start,
	};
}

function emptyFrame(divider: DividerCells): FrameLayout {
	return {
		cols: START_COLS,
		rows: START_ROWS,
		divider: divider,
		focused: 0 as PaneId,
		zoomed: false,
		panes: [],
		lines: [],
		segments: [],
		titles: [],
	};
}

export function openChecked(host: WindowHost, uri: string): void {
	const verdict = openable(uri);
	if (verdict.ok) {
		host.openLink(uri);
	} else {
		console.log(`haro: link refused, ${refusalText(verdict.error)}: ${uri}`);
	}
}

export function retryDelayMs(failures: int32): int32 {
	let delay = FIRST_RETRY_MS;
	for (let i: int32 = 0; i < failures && delay < LAST_RETRY_MS; i++) { delay *= 2; }
	return Math.min(delay, LAST_RETRY_MS);
}

export function open(
	this typeof WorkspaceView,
	host: WindowHost,
	started: Config,
	command: string,
	shellScripts: string | null,
	startIn: string | null,
	recording: string | null,
	link: ServerLink | null = null,
	attached: Attached | null = null,
	dial: Dial | null = null,
	label: string = "",
): WorkspaceView {
	const divider = dividerCellsOf(started);
	const font = CellFont.open(started, host.fontFamily);
	const [layout, setLayout] = createSignal<FrameLayout>(emptyFrame(divider));
	const [tabs, setTabs] = createSignal<SidebarHost[]>([]);
	const [paneMenu, setPaneMenu] = createSignal<PaneMenuTarget | null>(null);
	const [tabRename, setTabRename] = createSignal<TabRenameView | null>(null);
	const [agentFinder, setAgentFinder] = createSignal<AgentFinderView | null>(null);
	const [shown, setShown] = createSignal<HostId>(0 as HostId);
	const [sidebar, setSidebar] = createSignal<boolean>(started.sidebarVisible);
	const [toggled, setToggled] = createSignal<boolean | null>(null);
	const [look, setLook] = createSignal<FrameLook>(lookOf(started));
	const [chrome, setChrome] = createSignal<Chrome>(chromeOf(started));
	const [inset, setInset] = createSignal<number>(started.padding);
	const [spare, setSpare] = createSignal<number>(0);
	const [config, setConfig] = createSignal<Config>(started, { equals: false });
	const [layoutTweaks, setLayoutTweaks] = createSignal<LayoutTweak[]>([]);
	const v: WorkspaceView = {
		host: host,
		config: config,
		setConfig: setConfig,
		launch: {
			command: command,
			shellScripts: shellScripts,
			startIn: startIn,
			cwd: newPaneCwdOf(started),
			recording: recording,
		},
		hosts: [],
		issuedHosts: 0,
		lookingAt: null,
		shown: shown,
		setShown: setShown,
		pendingShow: null,
		begun: false,
		font: font,
		confirm: ConfirmModel.open(),
		hostDialog: HostDialogModel.open(),
		paneMenu: paneMenu, setPaneMenu: setPaneMenu,
		tabRename: tabRename,
		setTabRename: setTabRename,
		agentFinder: agentFinder,
		setAgentFinder: setAgentFinder,
		guestPopupOpen: (): boolean => false,
		layoutRoot: (): HaroLayout | null => null,
		sidebarTakesSpare: (): boolean => false,
		shot: notDrawnYet,
		layoutTweaks: layoutTweaks, setLayoutTweaks: setLayoutTweaks,
		notify: host.notify,
		openLink: (uri: string, at: HostPane): void => { openChecked(host, uri); },
		kept: [],
		store: openViewStore(host.viewStore, (problem: string): void => {
			host.report.note(problem);
		}),
		layout: layout,
		setLayout: setLayout,
		tabs: tabs,
		setTabs: setTabs,
		sidebarShown: accessor((): boolean => toggled() ?? sidebar()),
		setSidebarWanted: setSidebar,
		setSidebarToggled: setToggled,
		look: look,
		setLook: setLook,
		chrome: chrome,
		setChrome: setChrome,
		inset: inset,
		setInset: setInset,
		areaWidth: 0,
		areaHeight: 0,
		spare: spare,
		setSpare: setSpare,
		spareMeasured: 0,
		cols: START_COLS,
		rows: START_ROWS,
		refitAll: false,
		hooks: [],
		closing: null,
		keepsEnded: recording !== null,
		quitting: false,
		started: (first: RunningPane): void => {},
		attached: attached,
	};
	const primary = v.made(label, dial, link === null && dial === null);
	primary.link = link;
	v.hosts.push(primary);
	v.setLayoutTweaks(storedTweaks(v));
	return v;
}

const LAYOUT_TWEAKS_KEY = "layout.tweaks";

function storedTweaks(v: WorkspaceView): LayoutTweak[] {
	const text = v.store.get(LAYOUT_TWEAKS_KEY);
	if (text === null) { return []; }
	const parsed = JSON.parse<LayoutTweak[]>(text);
	if (!parsed.ok) {
		v.host.report.note(`view store: ${LAYOUT_TWEAKS_KEY} is not a list of layout tweaks (${parsed.error}); ignored`);
		return [];
	}
	return parsed.value;
}

export function tweakLayout(this v: WorkspaceView, command: string, changed: Result<LayoutTweak[], string>): void {
	if (!changed.ok) {
		v.host.report.note(`${command}: ${changed.error}`);
		return;
	}
	v.setLayoutTweaks(changed.value);
	v.store.set(LAYOUT_TWEAKS_KEY, JSON.stringify(changed.value));
	v.redraw();
}

function made(
	this v: WorkspaceView,
	label: string,
	dial: Dial | null,
	inProcess: boolean,
): LinkedHost {
	const id = v.issuedHosts as HostId;
	v.issuedHosts += 1;
	const created = Workspace.create(dividerCellsOf(v.config()));
	if (!created.ok) {
		throw new Error(`workspace: ${created.error.toString()}`);
	}
	const h = v.host;
	const paneHost: PaneHost = {
		desktopFor: (pane: PaneId): Desktop => v.desktopFor({ host: id, pane: pane }),
		eventsFor: (pane: PaneId): HostEvents => v.eventsFor({ host: id, pane: pane }),
		report: h.report,
		timing: h.timing,
		keyHook: h.keyHook,
		shellHook: h.shellHook,
		metrics: v.font.metrics,
		started: v.config(),
		stats: h.stats,
	};
	const panes = Panes.open(v.launch, paneHost, 0, 0);
	if (v.hosts.length > 0) {
		panes.cellWidth = v.hosts[0].panes.cellWidth;
		panes.cellHeight = v.hosts[0].panes.cellHeight;
	}
	return {
		id: id,
		label: label,
		dial: dial,
		inProcess: inProcess,
		link: null,
		w: created.value,
		contexts: [], watches: [],
		panes: panes,
		state: inProcess ? LinkState.InProcess : LinkState.Connecting,
		reason: "",
		failures: 0,
		retry: null,
		dialing: false,
		queue: [],
		draining: false,
		inbox: [],
		receiving: false,
		lostWhy: null,
		rttMs: null,
		predicting: false,
		paused: false,
		held: [],
		heldBytes: 0,
	};
}

export function primary(this v: WorkspaceView): LinkedHost {
	return v.hosts[0];
}

export function hostOf(this v: WorkspaceView, id: HostId): LinkedHost | null {
	for (const h of v.hosts) {
		if (h.id == id) { return h; }
	}
	return null;
}

export function shownHost(this v: WorkspaceView): LinkedHost {
	return v.hostOf(v.shown()) ?? v.primary();
}

function show(this v: WorkspaceView, id: HostId): void {
	v.setShown(id);
	flush();
}

function labelOf(this v: WorkspaceView, h: LinkedHost): string {
	return h.label == "" ? LOCAL_LABEL : h.label;
}

function hooksOf(this v: WorkspaceView, id: HostPane): PaneHooks {
	for (const h of v.hooks) {
		if (h.id == id) { return h; }
	}
	const made: PaneHooks = {
		id: id,
		wake: null,
		menu: null,
		closeRequest: null,
		config: null,
	};
	v.hooks.push(made);
	return made;
}

function eventsFor(this v: WorkspaceView, id: HostPane): HostEvents {
	return {
		onWake: (handler: () => void): void => { v.hooksOf(id).wake = handler; },
		onMenu: (handler: (item: string) => void): void => {
			v.hooksOf(id).menu = handler;
		},
		onCloseRequest: (handler: () => void): void => {
			v.hooksOf(id).closeRequest = handler;
		},
		onConfig: (handler: (change: ConfigChange) => void): void => {
			v.hooksOf(id).config = handler;
		},
	};
}

function desktopFor(this v: WorkspaceView, id: HostPane): Desktop {
	const h = v.host;
	return {
		setTitle: (title: string, belled: boolean): void => { v.titled(id); },
		notify: (title: string, body: string): void => v.notify(title, body),
		openLink: (uri: string): void => { v.openLink(uri, id); },
		attention: h.attention,
		setHand: h.setHand,
		exited: (code: int32): void => { v.exited(id, code); },
		windowAction: (action: Action): void => { v.windowAction(action); },
		viewCommand: (named: string): void => { v.viewCommand(named); },
		looking: (on: boolean): void => { v.looking(id, on); },
		stateChanged: (): void => { v.showHosts(); },
	};
}

function looking(this v: WorkspaceView, id: HostPane, on: boolean): void {
	const at = v.lookingAt;
	if (on) {
		v.lookingAt = id;
	} else if (at !== null && at.host == id.host && at.pane == id.pane) {
		v.lookingAt = null;
	}
	v.markLooked();
}

function alertAgents(
	this v: WorkspaceView,
	h: LinkedHost,
	before: PaneContext[],
): void {
	const at = v.lookingAt;
	const lookingAt = at !== null && at.host == h.id ? at.pane : null;
	for (const a of alertsOf(before, h.contexts, lookingAt)) {
		const name = visibleText(appLabel(a.app == "" ? "agent" : a.app));
		const message = visibleText(a.message);
		const where = v.placeOf(h, a.pane);
		const body = message == "" ? where : `${where}: ${message}`;
		if (a.alert == Alert.NeedsYou) {
			v.notify(`${name} needs you`, body);
			v.host.attention();
		} else {
			v.notify(`${name} finished`, body);
		}
	}
}

function placeOf(this v: WorkspaceView, h: LinkedHost, pane: PaneId): string {
	const tab = h.w.tabs.find((t: Tab): boolean =>
		t.root.panes().some((p: Pane): boolean => p.id == pane));
	const session = tab === null ? null : h.w.sessionWith(tab.session);
	const label = session === null
		? `pane ${pane as int32}`
		: sessionLabel(session, h.w.tabs, h.contexts);
	return v.hosts.length > 1 ? `${v.labelOf(h)} · ${label}` : label;
}

function markLooked(this v: WorkspaceView): void {
	const at = v.lookingAt;
	if (at === null) { return; }
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	const context = h.contexts.find((c: PaneContext): boolean =>
		c.pane == at.pane);
	if (context === null || context.turns <= context.seen) { return; }
	if (h.inProcess) {
		const watch = h.watches.find((w: ContextWatch): boolean =>
			w.value.pane == at.pane);
		if (watch === null || !watch.looked(context.turns)) { return; }
		h.contexts = h.contexts.filter((c: PaneContext): boolean =>
			c.pane != at.pane);
		h.contexts.push(watch.value.copied());
		v.setTabs(v.sidebarHosts());
		return;
	}
	const link = h.link;
	if (link !== null && countsSeenTurns(link.version)) {
		link.send({ kind: MessageKind.Looked, pane: at.pane, turns: context.turns });
	}
}

function syncSession(this v: WorkspaceView, at: HostSession): void {
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	const session = h.w.sessions.find((s: Session): boolean => s.id == at.session);
	const context = session === null ? null : firstContext(session, h.w.tabs, h.contexts);
	if (context === null || context.upstream == "" || context.syncing) { return; }
	const link = h.link;
	if (link === null || !tracksUpstream(link.version)) {
		v.focusedModel()?.notify(`${v.labelOf(h)} cannot sync ${context.branch}: its server is older than protocol 10 or not attached`);
		return;
	}
	link.send({ kind: MessageKind.Sync, pane: context.pane });
}

export function paneAt(this v: WorkspaceView, id: HostPane): RunningPane | null {
	return v.hostOf(id.host)?.panes.paneOf(id.pane) ?? null;
}

function focusedAt(this v: WorkspaceView): HostPane | null {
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

function focusedHooks(this v: WorkspaceView): PaneHooks | null {
	const id = v.focusedAt();
	if (id === null) { return null; }
	return v.hooksOf(id);
}

export function badgeOf(hosts: SidebarHost[]): int32 {
	let count: int32 = 0;
	for (const h of hosts) {
		for (const a of h.agents) {
			if (a.state == ProgramState.Blocked || a.state == ProgramState.Error ||
				a.state == ProgramState.Done) { count++; }
		}
	}
	return count;
}

export function connect(this v: WorkspaceView): void {
	createEffect(
		(): int32 => badgeOf(v.tabs()),
		(count: int32, was: int32 | null): Cleanup | null => {
			if (count != (was ?? 0)) { v.host.setBadge(count); }
			return null;
		},
	);
	const events = v.host.events;
	events.onWake((): void => {
		for (const h of v.hooks) {
			const wake = h.wake;
			const host = v.hostOf(h.id.host);
			if (wake !== null && (host === null || host.inProcess)) { wake(); }
		}
	});
	events.onMenu((item: string): void => {
		const menu = v.focusedHooks()?.menu ?? null;
		if (menu !== null) { menu(item); }
	});
	events.onCloseRequest((): void => {
		const request = v.focusedHooks()?.closeRequest ?? null;
		if (request !== null) {
			request();
		} else {
			v.closeWindow();
		}
	});
	events.onConfig((change: ConfigChange): void => {
		v.reconfigure(change);
		for (const h of v.hooks) {
			const config = h.config;
			if (config !== null) { config(change); }
		}
	});
}

function reconfigure(this v: WorkspaceView, change: ConfigChange): void {
	if (change.outcome === ConfigOutcome.Refused) { return; }
	const c = change.config;
	const dragged = c.sidebarWidth == v.config().sidebarWidth ? v.chrome().sidebarCols : null;
	v.setConfig(c);
	v.launch.cwd = newPaneCwdOf(c);
	v.setLook(lookOf(c));
	v.setChrome({ ...chromeOf(c), sidebarCols: dragged ?? c.sidebarWidth as int32 });
	v.setInset(c.padding);
	v.setSidebarWanted(c.sidebarVisible);
	v.setSidebarToggled(null);
	for (const h of v.hosts) { h.w.dividerCells = dividerCellsOf(c); }
	flush();
	v.font.reconfigured(c, change.family);
	v.relayout();
}

export function laidOut(this v: WorkspaceView, e: NeonEvent): void {
	if (e.width <= 0 || e.height <= 0) { return; }
	if (e.width == v.areaWidth && e.height == v.areaHeight) { return; }
	v.areaWidth = e.width;
	v.areaHeight = e.height;
	v.spareMeasured = v.spareTaken() ? v.spare() : 0;
	v.relayout();
}

function spareTaken(this v: WorkspaceView): boolean {
	return v.sidebarShown() && v.sidebarTakesSpare();
}

export function relayout(this v: WorkspaceView): void {
	const measured = v.font.measured();
	if (!measured.ok) {
		v.host.report.note(`font: ${measured.error}`);
		const text = `Haro could not measure the font: ${measured.error}`;
		v.focusedModel()?.notify(text);
		return;
	}
	if (v.areaWidth <= 0) { return; }
	const inset = v.inset();
	const across = Math.max(v.areaWidth + v.spareMeasured - 2 * inset, 0) as float32;
	const down = Math.max(v.areaHeight - 2 * inset, 0) as float32;
	const size = gridSize(
		PixelRatio.getPixelSizeForLayoutSize(across) as int32,
		PixelRatio.getPixelSizeForLayoutSize(down) as int32,
		v.font.cellPx,
		v.font.rowPx,
	);
	if (!size.ok) { return; }
	for (const h of v.hosts) {
		const p = h.panes;
		if (p.cellWidth != v.font.cellPx || p.cellHeight != v.font.rowPx) {
			p.cellWidth = v.font.cellPx;
			p.cellHeight = v.font.rowPx;
			v.refitAll = true;
		}
	}
	v.cols = size.value[0];
	v.rows = size.value[1];
	v.setSpare(v.spareTaken() ? Math.max((across as number) - (v.cols as number) * v.font.metrics.cellWidth(), 0) : 0);
	v.fitAll();
}

export function fitAll(this v: WorkspaceView): void {
	let served = false;
	for (const h of v.hosts) {
		if (h.inProcess) {
			v.sendTo(h, { kind: CommandKind.Fit });
		} else {
			served = true;
			const session = h.w.activeSession();
			if (session !== null) {
				session.cols = v.cols;
				session.rows = v.rows;
			}
			h.link?.fit(v.cols, v.rows);
		}
	}
	if (served) {
		v.refitPanes();
		v.redraw();
	}
}

export function send(this v: WorkspaceView, c: WorkspaceCommand): void {
	v.sendTo(v.shownHost(), c);
}

export function sendTo(this v: WorkspaceView, h: LinkedHost, c: WorkspaceCommand): void {
	if (h.inProcess) {
		h.queue.push(c);
		if (h.draining) { return; }
		const _drained = v.drain(h);
		return;
	}
	const link = h.link;
	if (link === null) {
		v.focusedModel()?.notify(`${v.labelOf(h)} is ${stateText(h)}${reasonText(h)}`);
		return;
	}
	if (c.kind == CommandKind.Fit) {
		link.fit(v.cols, v.rows);
	} else {
		link.command(c);
	}
}

async function drain(this v: WorkspaceView, h: LinkedHost): Promise<void> {
	h.draining = true;
	while (h.queue.length > 0 && !v.quitting) {
		const next = h.queue.shift();
		if (next !== undefined) { await v.run(h, next); }
	}
	h.draining = false;
}

function refused(
	this v: WorkspaceView,
	c: WorkspaceCommand,
	e: WorkspaceError,
): void {
	match (e) {
		WorkspaceError.NoTabAtIndex => {},
		WorkspaceError.NoRoomToSplit => {
			v.focusedModel()?.notify("This pane has no room to split.");
		},
		_ => {
			const kind = c.kind.toString();
			v.host.report.note(`workspace: ${kind} refused: ${e.toString()}`);
		},
	}
}

function notStarted(this v: WorkspaceView, h: LinkedHost, id: PaneId, error: TermError): void {
	if (!h.inProcess) {
		v.host.report.note(`pane ${id as int32}: the window could not show it: ${error.toString()}`);
		v.focusedModel()?.notify(`Pane ${id as int32} could not be shown (${error.toString()})`);
		return;
	}
	if (h.panes.running.length == 0) {
		v.host.report.fail(`open: ${error.toString()}`);
		return;
	}
	v.shellFailed(error.toString());
	h.queue.push({ kind: CommandKind.ClosePane, pane: id });
}

function shellFailed(this v: WorkspaceView, why: string): void {
	v.focusedModel()?.notify(
		`The shell did not start (${why}): check command in config.ms, or --shell`,
	);
}

async function run(this v: WorkspaceView, h: LinkedHost, c: WorkspaceCommand): Promise<void> {
	const applied = h.w.apply(c, v.cols, v.rows);
	if (!applied.ok) {
		v.refused(c, applied.error);
		return;
	}
	await v.applyEvents(h, applied.value);
}

function markSides(h: LinkedHost): void {
	for (const tab of h.w.tabs) {
		const session = h.w.sessionWith(tab.session);
		if (session === null) { throw new Error("tab has no session"); }
		for (const pane of tab.root.panes()) {
			const context = h.contexts.find((c: PaneContext): boolean => c.pane == pane.id);
			const open = context !== null && takesPaneKeys(context.foreground)
				? 0 as BitSet<Direction>
				: h.w.openSides(tab, pane.id, session.cols, session.rows);
			h.panes.paneOf(pane.id)?.model.io.openSides(open);
		}
	}
}

function refitPanes(this v: WorkspaceView): void {
	v.refitAll = false;
	for (const h of v.hosts) {
		for (const tab of h.w.tabs) {
			const session = h.w.sessionWith(tab.session);
			if (session === null) { throw new Error("tab has no session"); }
			for (const p of tab.layout(session.cols, session.rows, h.w.dividerCells)) {
				h.panes.refit(p.pane.id, p.rect);
			}
		}
	}
}

async function applyEvents(
	this v: WorkspaceView,
	h: LinkedHost,
	events: WorkspaceEvent[],
): Promise<void> {
	const firstStart = h.panes.running.length == 0 && v.hooks.length == 0;
	for (const e of events) {
		if (e.kind == EventKind.WorkspaceEmpty) {
			if (await v.emptied(h)) { return; }
			continue;
		}
		if (e.kind == EventKind.PaneClosed) { v.forget({ host: h.id, pane: e.pane }); }
		const failed = await h.panes.applyEvent(e);
		if (e.kind == EventKind.PaneOpened) {
			if (failed !== null) {
				v.notStarted(h, e.pane, failed);
			} else {
				const _metadata = v.learnCwd({ host: h.id, pane: e.pane });
			}
		}
	}
	if (v.refitAll) { v.refitPanes(); }
	markSides(h);
	v.follow(h);
	v.redraw();
	const first = h.panes.running.length > 0 ? h.panes.running[0] : null;
	if (firstStart && first !== null) {
		const started = v.started;
		v.started = (later: RunningPane): void => {};
		started(first);
	}
}

async function emptied(this v: WorkspaceView, h: LinkedHost): Promise<boolean> {
	if (v.hosts.some((other: LinkedHost): boolean => other.w.tabs.length > 0)) {
		v.host.report.note(`the last pane on ${v.labelOf(h)} closed`);
		if (!h.inProcess) {
			h.link?.detach();
			h.link = null;
			h.inbox = [];
			h.state = LinkState.Offline;
			h.reason = "no shells";
		}
		v.showHosts();
		return false;
	}
	v.host.report.note("the last pane closed");
	await v.quit();
	return true;
}

function follow(this v: WorkspaceView, h: LinkedHost): void {
	const pending = v.pendingShow;
	if (pending === null || !(pending == h.id) || h.w.tabs.length == 0) { return; }
	v.pendingShow = null;
	v.show(h.id);
}

function forget(this v: WorkspaceView, id: HostPane): void {
	const host = v.hostOf(id.host);
	if (host !== null) {
		host.contexts = host.contexts.filter((c: PaneContext): boolean =>
			c.pane != id.pane);
		host.watches = host.watches.filter((w: ContextWatch): boolean =>
			w.value.pane != id.pane);
	}
	v.hooks = v.hooks.filter((h: PaneHooks): boolean => !(h.id == id));
}

function forgetHost(this v: WorkspaceView, host: HostId): void {
	v.hooks = v.hooks.filter((h: PaneHooks): boolean => !(h.id.host == host));
}

function titleOf(this v: WorkspaceView, id: HostPane): string {
	return v.paneAt(id)?.model.title ?? "";
}

function contextOf(this v: WorkspaceView, id: HostPane): PaneContext | null {
	return v.hostOf(id.host)?.contexts.find(
		(c: PaneContext): boolean => c.pane == id.pane) ?? null;
}

function cwdOf(this v: WorkspaceView, id: HostPane): string {
	return v.contextOf(id)?.cwd ?? "";
}

async function learnCwd(this v: WorkspaceView, id: HostPane): Promise<void> {
	const host = v.hostOf(id.host);
	const pane = v.paneAt(id);
	if (host === null || !host.inProcess || pane === null) { return; }
	let watch = host.watches.find((w: ContextWatch): boolean =>
		w.value.pane == id.pane);
	if (watch === null) {
		watch = ContextWatch.create(id.pane);
		host.watches.push(watch);
	}
	let changed = false;
	try {
		changed = await refresh(pane.shell, watch);
	} catch (error) {
		watch.value = { ...watch.value, error: `metadata: ${error}` };
		changed = true;
	}
	if (!changed || v.paneAt(id) !== pane) { return; }
	const before = host.contexts;
	host.contexts = host.contexts.filter((c: PaneContext): boolean =>
		c.pane != id.pane);
	host.contexts.push(watch.value.copied());
	markSides(host);
	v.alertAgents(host, before);
	v.setTabs(v.sidebarHosts());
	v.redraw();
	v.markLooked();
}

function titled(this v: WorkspaceView, id: HostPane): void {
	v.redraw();
	const _cwd = v.learnCwd(id);
}

function paneScroll(r: ScrollReport | null): PaneScroll | null {
	if (r === null || r.alternate) { return null; }
	return { total: r.total, offset: r.offset, len: r.len, fromBottom: Math.max(0, r.total - r.offset - r.len) as int32 };
}

function belled(this v: WorkspaceView, h: LinkedHost, ids: PaneId[]): boolean {
	for (const id of ids) {
		if (h.panes.paneOf(id)?.model.belled ?? false) { return true; }
	}
	return false;
}

function stateText(h: LinkedHost): string {
	return match (h.state) {
		LinkState.InProcess | LinkState.Connected => "",
		LinkState.Connecting => "connecting",
		LinkState.Uploading => "uploading",
		LinkState.Unkept => "no session keeping",
		LinkState.Offline => "offline",
		LinkState.Refused => "refused",
	};
}

export function latencyText(rttMs: float64 | null): string {
	return rttMs === null ? "" : `\u{b7} ${Math.round(rttMs)} ms`;
}

function reasonText(h: LinkedHost): string {
	return h.reason == "" ? "" : ` (${h.reason})`;
}

function live(h: LinkedHost): boolean {
	return h.state == LinkState.InProcess ||
		h.state == LinkState.Connected ||
		h.state == LinkState.Unkept;
}

function sidebarTabs(this v: WorkspaceView, h: LinkedHost): SidebarTab[] {
	const out: SidebarTab[] = [];
	const shown = h.id == v.shown();
	for (const tab of h.w.tabs) {
		const ids = tab.root.panes().map((p: Pane): PaneId => p.id);
		const rows: SidebarPane[] = ids.map((id: PaneId): SidebarPane => {
			const at: HostPane = { host: h.id, pane: id };
			const context = v.contextOf(at);
			const model = v.paneAt(at)?.model ?? null;
			return {
				id: id as int32,
				title: v.paneLabelOf(h, id),
				cwd: v.cwdOf(at),
				branch: context?.branch ?? "",
				focused: id == tab.focused,
				badge: "",
				program: programName(context?.foreground ?? []),
				argv: context?.foreground ?? [],
				resumes: context?.resumes ?? "",
				zoomed: tab.zoomed !== null && tab.zoomed == id,
				scroll: paneScroll(model?.scroll ?? null),
				selection: model?.reaching ?? null,
			};
		});
		const active = h.w.active;
		out.push({
			id: tab.id as int32,
			session: tab.session as int32,
			title: tabLabel(tab, h.w.tabs),
			active: shown && active !== null && active == tab.id,
			attention: v.belled(h, ids),
			zoomed: tab.zoomed !== null,
			panes: rows,
		});
	}
	return out;
}

export function sidebarHosts(this v: WorkspaceView): SidebarHost[] {
	const headed = v.hosts.length > 1 || v.primary().label != "";
	return v.hosts.map((h: LinkedHost): SidebarHost => {
		const tabs = v.sidebarTabs(h);
		const active = h.w.activeTab();
		const sessions = h.w.sessions.map((s: Session): SidebarSession => {
			const context = firstContext(s, h.w.tabs, h.contexts);
			const name = sessionLabel(s, h.w.tabs, h.contexts);
			return {
				id: s.id as int32, name: name, named: s.name != "",
				cwd: context?.cwd ?? "", detail: sessionDetail(name, context),
				upstream: context?.upstream ?? "", ahead: context?.ahead ?? 0,
				behind: context?.behind ?? 0, syncing: context?.syncing ?? false,
				active: active !== null && active.session == s.id,
				tabs: tabs.filter((tab: SidebarTab): boolean =>
					tab.session == (s.id as int32)),
			};
		});
		return {
			id: h.id as int32,
			label: v.labelOf(h),
			state: stateText(h),
			latency: h.state == LinkState.Connected ? latencyText(h.rttMs) : "",
			reason: h.reason,
			header: headed,
			shown: h.id == v.shown(),
			live: live(h),
			sessions: sessions,
			agents: sidebarAgents(h.w, h.contexts, h.id == v.shown(),
				(pane: PaneId): string => v.titleOf({ host: h.id, pane: pane })),
			metadataError: h.contexts.map((c: PaneContext): string => c.error)
				.filter((s: string): boolean => s != "").join("\n"),
			tabs: tabs,
			home: h.id == (0 as HostId) ? homeDir() : "",
		};
	});
}

function renameTarget(this v: WorkspaceView, at: HostTab): Tab | null {
	const h = v.hostOf(at.host);
	if (h === null || h.id != v.shown() || !live(h)) { return null; }
	const active = h.w.activeTab();
	if (active === null) { return null; }
	const session = active.session;
	return h.w.tabs.find((t: Tab): boolean =>
		t.id == at.tab && t.session == session);
}

function showHosts(this v: WorkspaceView): void {
	const editing = v.tabRename();
	if (editing !== null && v.renameTarget({
		host: editing.host, tab: editing.tab,
	}) === null) { v.setTabRename(null); }
	v.setTabs(v.sidebarHosts());
	flush();
}

function paneTitle(this v: WorkspaceView, h: LinkedHost, id: PaneId): string {
	return v.config().paneTitle == PaneTitle.None ? "" : v.paneLabelOf(h, id);
}

function paneLabelOf(this v: WorkspaceView, h: LinkedHost, id: PaneId): string {
	const context = h.contexts.find((c: PaneContext): boolean => c.pane == id);
	const app = context === null ? "" : appOf(context.programs, "");
	const argv = context === null ? [] : context.foreground;
	return paneLabel(programOf(app, argv), v.titleOf({ host: h.id, pane: id }));
}

function withTabs(this v: WorkspaceView): LinkedHost | null {
	if (v.shownHost().w.tabs.length > 0) { return v.shownHost(); }
	for (const h of v.hosts) {
		if (h.w.tabs.length > 0) { return h; }
	}
	return null;
}

export function redraw(this v: WorkspaceView): void {
	const h = v.withTabs();
	if (h !== null && !(h.id == v.shown())) { v.show(h.id); }
	const tab = h?.w.activeTab() ?? null;
	if (h === null || tab === null) {
		v.setPaneMenu(null);
		v.showHosts();
		return;
	}
	const f = frameOf(
		tab,
		v.cols,
		v.rows,
		h.w.dividerCells,
		(id: PaneId): string => v.paneTitle(h, id),
	);
	const menu = v.paneMenu();
	if (menu !== null && (menu.at.host != h.id || !f.panes.some((p): boolean => p.pane.id == menu.at.pane))) {
		v.setPaneMenu(null);
	}
	v.setLayout(f);
	v.showHosts();
	for (const p of f.panes) {
		const model = h.panes.paneOf(p.pane.id)?.model ?? null;
		model?.placeCursor();
	}
	const focused = v.focusedModel();
	if (focused === null) { return; }
	const all = h.panes.running.map((r: RunningPane): PaneId => r.id);
	v.host.setTitle(focused.title, v.belled(h, all));
	v.giveKeyboardToPane();
}

export function builtInOwnsKeyboard(this v: WorkspaceView): boolean {
	return v.confirm.visible() || v.hostDialog.visible() || v.tabRename() !== null ||
		v.paneMenu() !== null || v.agentFinder() !== null;
}

export function paneOwnsKeyboard(this v: WorkspaceView): boolean {
	return !v.builtInOwnsKeyboard() && !v.guestPopupOpen();
}

export function giveKeyboardToPane(this v: WorkspaceView): void {
	if (v.paneOwnsKeyboard()) { v.focusedModel()?.grid?.focus(); }
}

function exited(this v: WorkspaceView, id: HostPane, code: int32): void {
	v.host.report.note(`pane ${id.pane as int32}: the shell exited with code ${code}`);
	const h = v.hostOf(id.host);
	if (h !== null && h.inProcess) {
		const _metadata = v.learnCwd(id);
	}
	if (v.keepsEnded || h === null || !h.inProcess) { return; }
	v.sendTo(h, { kind: CommandKind.ClosePane, pane: id.pane });
}

async function closeHostShells(h: LinkedHost): Promise<void> {
	const shells = h.panes.running.map((r: RunningPane): RunningPane => r);
	for (const r of shells) { await closed(r.shell); }
}

export async function closeShells(this v: WorkspaceView): Promise<void> {
	for (const h of v.hosts) { await closeHostShells(h); }
}

export async function quit(this v: WorkspaceView): Promise<void> {
	if (v.quitting) { return; }
	v.quitting = true;
	for (const h of v.hosts) {
		const retry = h.retry;
		if (retry !== null) { clearTimeout(retry); }
		h.retry = null;
		h.link?.detach();
	}
	await v.closeShells();
	v.host.quit();
}

async function busyCount(this v: WorkspaceView, h: LinkedHost, ids: PaneId[]): Promise<int32> {
	let busy: int32 = 0;
	const link = h.link;
	for (const id of ids) {
		const pane = h.panes.paneOf(id);
		if (pane === null) { continue; }
		const running = h.inProcess || link === null
			? !(await pane.foregroundIsShell())
			: await link.busy(id);
		if (running) { busy += 1; }
	}
	return busy;
}

async function askClose(
	this v: WorkspaceView,
	what: Closing,
	h: LinkedHost,
	ids: PaneId[],
	then: WorkspaceCommand | null,
): Promise<void> {
	if (v.confirm.visible()) { return; }
	const confirming = v.config().confirmClose;
	const busy = confirming ? await v.busyCount(h, ids) : 0;
	const pending: HostCommand | null = then === null ? null : { host: h.id, command: then };
	if (!closeNeedsConfirm(busy == 0, confirming)) {
		v.closeNow(pending);
		return;
	}
	v.closing = pending;
	const asked: CloseAsk = {
		what: what,
		program: "",
		count: ids.length as int32,
	};
	v.confirm.ask(asked, v.font.metrics.cellWidth(), v.areaWidth);
	flush();
}

function closeNow(this v: WorkspaceView, then: HostCommand | null): void {
	if (then === null) {
		const _quit = v.quit();
		return;
	}
	const h = v.hostOf(then.host);
	if (h !== null) { v.sendTo(h, then.command); }
}

export function confirmed(this v: WorkspaceView): void {
	v.confirm.dismiss();
	const then = v.closing;
	v.closing = null;
	v.closeNow(then);
}

export function cancelled(this v: WorkspaceView): void {
	v.confirm.dismiss();
	v.closing = null;
	flush();
	v.giveKeyboardToPane();
}

export function askClosePane(this v: WorkspaceView, id: HostPane): void {
	const h = v.hostOf(id.host);
	if (h === null) { return; }
	const close: WorkspaceCommand = { kind: CommandKind.ClosePane, pane: id.pane };
	const _asked = v.askClose(Closing.Pane, h, [id.pane], close);
}

function askCloseTab(this v: WorkspaceView, at: HostTab | null = null): void {
	const h = at === null ? v.shownHost() : v.hostOf(at.host);
	if (h === null) { return; }
	const tab = at === null ? h.w.activeTab() : h.w.tabWith(at.tab);
	if (tab === null) { return; }
	const ids = tab.root.panes().map((p: Pane): PaneId => p.id);
	const close: WorkspaceCommand = { kind: CommandKind.CloseTab, tab: tab.id };
	const _asked = v.askClose(Closing.Tab, h, ids, close);
}

export function closeWindow(this v: WorkspaceView): void {
	v.host.report.note("Close Window, Quit or a keybind asked to close");
	if (v.hosts.some((h: LinkedHost): boolean => !h.inProcess)) {
		const _detached = v.quit();
		return;
	}
	const h = v.primary();
	const ids = h.panes.running.map((r: RunningPane): PaneId => r.id);
	const _asked = v.askClose(Closing.Window, h, ids, null);
}

export function focusPane(this v: WorkspaceView, id: HostPane): void {
	const h = v.hostOf(id.host);
	if (h === null) { return; }
	if (!(h.id == v.shown())) {
		v.show(h.id);
		v.redraw();
	}
	v.sendTo(h, { kind: CommandKind.FocusPane, pane: id.pane });
}

export function allTabs(this v: WorkspaceView): HostTab[] {
	const out: HostTab[] = [];
	for (const h of v.hosts) {
		for (const tab of h.w.tabs) { out.push({ host: h.id, tab: tab.id }); }
	}
	return out;
}

export function selectTab(this v: WorkspaceView, id: HostTab): void {
	const h = v.hostOf(id.host);
	if (h === null) { return; }
	for (let i: int32 = 0; i < h.w.tabs.length; i++) {
		if (h.w.tabs[i].id == id.tab) {
			if (!(h.id == v.shown())) {
				v.show(h.id);
				v.redraw();
			}
			v.sendTo(h, { kind: CommandKind.SelectTab, tab: id.tab });
			return;
		}
	}
}

function currentTabs(this v: WorkspaceView): HostTab[] {
	const h = v.shownHost();
	const active = h.w.activeTab();
	if (active === null) { return []; }
	return h.w.sessionTabs(active.session).map((tab: Tab): HostTab => ({
		host: h.id, tab: tab.id,
	}));
}

function cycleTab(this v: WorkspaceView, by: int32): void {
	const all = v.currentTabs();
	if (all.length == 0) { return; }
	const h = v.shownHost();
	const active = h.w.active;
	let at: int32 = 0;
	if (active !== null) {
		const here: HostTab = { host: h.id, tab: active };
		at = all.findIndex((t: HostTab): boolean => t == here) as int32;
	}
	const count = all.length as int32;
	v.selectTab(all[(((at + by) % count) + count) % count]);
}

function gotoTab(this v: WorkspaceView, index: int32): void {
	const all = v.currentTabs();
	if (index < all.length) { v.selectTab(all[index]); }
}

function split(this v: WorkspaceView, axis: Axis, before: boolean, at: HostPane | null): void {
	const h = at === null ? v.shownHost() : v.hostOf(at.host);
	if (h === null) { return; }
	const id = at?.pane ?? h.w.focusedPane();
	if (id === null) { return; }
	const link = h.link;
	if (before && link !== null && !splitsBefore(link.version)) {
		v.focusedModel()?.notify(`No split left or up: ${v.labelOf(h)} runs an older ` +
			`Haro server (protocol ${link.version}). It is replaced once its shells are closed.`);
		return;
	}
	v.sendTo(h, { kind: CommandKind.Split, pane: id, axis: axis, before: before });
}

export function dismissPaneMenu(this v: WorkspaceView): void {
	v.setPaneMenu(null);
	flush();
	v.giveKeyboardToPane();
}

export function swapPane(this v: WorkspaceView, at: HostPane, active: PaneId): void {
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	const link = h.link;
	if (link !== null && !swapsPanes(link.version)) {
		v.focusedModel()?.notify(`Swap requires a newer Haro server (current protocol ${link.version}).`);
		return;
	}
	v.sendTo(h, { kind: CommandKind.SwapPanes, pane: at.pane, active: active });
}

function resized(this v: WorkspaceView, direction: Direction): void {
	const cells = v.config().paneResizeStep as int32;
	v.send({ kind: CommandKind.Resize, direction: direction, cells: cells });
}

export function toggleSidebar(this v: WorkspaceView): void {
	v.setSidebarToggled(!v.sidebarShown());
	flush();
}

function resizeSidebar(this v: WorkspaceView, cols: int32): void {
	const fitted = Math.min(Math.max(cols, 1), MAX_SIDEBAR_WIDTH as int32);
	if (fitted == v.chrome().sidebarCols) { return; }
	v.setChrome({ ...v.chrome(), sidebarCols: fitted });
	flush();
}

export function newTabOn(this v: WorkspaceView, id: HostId): void {
	const h = v.hostOf(id);
	if (h === null) { return; }
	if (!h.inProcess && h.link === null) {
		v.retryNow(h);
		v.focusedModel()?.notify(`${v.labelOf(h)} is ${stateText(h)}${reasonText(h)}; connecting again`);
		return;
	}
	if (h.w.tabs.length > 0) {
		if (!(h.id == v.shown())) {
			v.show(h.id);
			v.redraw();
		}
	} else {
		v.pendingShow = h.id;
	}
	v.sendTo(h, { kind: CommandKind.NewTab });
}

function hostChoices(this v: WorkspaceView): HostChoice[] {
	return v.hosts.map((h: LinkedHost): HostChoice => {
		return { id: h.id as int32, label: v.labelOf(h), state: stateText(h) };
	});
}

export function askHost(this v: WorkspaceView): void {
	v.hostDialog.askPick(v.hostChoices());
	flush();
}

export function askNewHost(this v: WorkspaceView): void {
	v.hostDialog.askAdd();
	flush();
}

function agentFinderShut(this v: WorkspaceView): void {
	v.setAgentFinder(null);
	flush();
	v.giveKeyboardToPane();
}

export function hostDialogShut(this v: WorkspaceView): void {
	v.hostDialog.shut();
	flush();
	v.giveKeyboardToPane();
}

export function addRemote(this v: WorkspaceView, label: string, dial: Dial): LinkedHost {
	const h = v.made(label, dial, false);
	v.hosts.push(h);
	v.showHosts();
	if (v.begun) { const _dialed = v.dialHost(h); }
	return h;
}

export function addHost(this v: WorkspaceView, label: string, address: string): string {
	const name = label.trim();
	if (name == "") { return "A host needs a label."; }
	if (v.hosts.some((h: LinkedHost): boolean => v.labelOf(h) == name)) {
		return `The label ${name} is taken.`;
	}
	const destination = destinationOf(address.trim());
	if (!destination.ok) { return `The address ${destination.error}.`; }
	const _added = v.addRemote(name, v.host.hostBook.dial(destination.value));
	v.kept.push({ label: name, address: destination.value });
	const saved = writeKept(v.host.hostBook.path, v.kept);
	if (saved.ok) {
		v.focusedModel()?.notify(`${name} is added and comes back the next time Haro opens.`);
	} else {
		v.host.report.note(`remote hosts: ${saved.error}`);
		v.focusedModel()?.notify(`${name} is added to this window, but Haro could not keep it: ${saved.error}`);
	}
	return "";
}

export function addHosts(this v: WorkspaceView, configured: Vec<RemoteHost>): void {
	const book = v.host.hostBook;
	for (const c of configured) { const _added = v.addRemote(c.label, book.dial(c.address)); }
	const kept = readKept(book.path);
	if (!kept.ok) {
		v.host.report.note(`remote hosts: ${kept.error}`);
		return;
	}
	for (const k of kept.value) {
		if (configured.some((c: RemoteHost): boolean => c.label == k.label)) { continue; }
		v.kept.push(k);
		const _added = v.addRemote(k.label, book.dial(k.address));
	}
}

export function askRemoveHost(this v: WorkspaceView): void {
	const choices = v.hostChoices().filter((c: HostChoice): boolean =>
		v.kept.some((k: RemoteHost): boolean => k.label == c.label)
	);
	if (choices.length == 0) {
		v.focusedModel()?.notify("No remote host added from the File menu is kept; hosts in config.ms leave by editing it.");
		return;
	}
	v.hostDialog.askForget(choices);
	flush();
}

export function hostPicked(this v: WorkspaceView, id: HostId): void {
	const forgetting = v.hostDialog.ask() == HostAsk.Forget;
	v.hostDialogShut();
	if (forgetting) {
		const _removed = v.removeHost(id);
	} else {
		v.newTabOn(id);
	}
}

export async function removeHost(this v: WorkspaceView, id: HostId): Promise<void> {
	const h = v.hostOf(id);
	if (h === null || h === v.primary()) { return; }
	v.kept = v.kept.filter((k: RemoteHost): boolean => k.label != h.label);
	const saved = writeKept(v.host.hostBook.path, v.kept);
	if (!saved.ok) { v.host.report.note(`remote hosts: ${saved.error}`); }
	const retry = h.retry;
	if (retry !== null) { clearTimeout(retry); }
	h.retry = null;
	h.dial = null;
	h.link?.detach();
	h.link = null;
	await v.dropPanes(h);
	v.hosts = v.hosts.filter((k: LinkedHost): boolean => !(k.id == id));
	if (v.pendingShow !== null && v.pendingShow == id) { v.pendingShow = null; }
	v.redraw();
}

function selectIn(this v: WorkspaceView, at: HostPane, name: string, request: SelectRequest): void {
	const p = v.paneAt(at);
	if (p === null) {
		v.host.report.note(`${name}: no pane ${at.pane as int32} on host ${at.host as int32}`);
		return;
	}
	p.model.select(request);
}

export function run(this v: WorkspaceView, c: AppCommand): void {
	match (c.kind) {
		AppCommandKind.CloseWindow => { v.closeWindow(); },
		AppCommandKind.StartWindowDrag => { v.host.startWindowDrag(); },
		AppCommandKind.TitleBarDoubleClick => { v.host.titleBarDoubleClick(); },
		AppCommandKind.OpenConfig => { v.host.openConfig(); },
		AppCommandKind.ReloadConfig => { v.host.reloadConfig(); },
		AppCommandKind.FontSize => {
			v.font.stepped(c.change);
			v.relayout();
		},
		AppCommandKind.SplitPane => { v.split(c.axis, c.before, c.pane); },
		AppCommandKind.ClosePane => {
			const id = c.pane ?? v.focusedAt();
			if (id !== null) { v.askClosePane(id); }
		},
		AppCommandKind.FocusPane => { v.focusPane(c.pane); },
		AppCommandKind.DismissPaneMenu => { v.setPaneMenu(null); },
		AppCommandKind.FocusDirection => {
			v.send({ kind: CommandKind.FocusDirection, direction: c.direction, from: null });
		},
		AppCommandKind.CyclePane => { v.send({ kind: CommandKind.CyclePane, by: c.by }); },
		AppCommandKind.ResizePane => { v.resized(c.direction); },
		AppCommandKind.ZoomPane => {
			const at = c.pane;
			const h = at === null ? v.shownHost() : v.hostOf(at.host);
			if (h !== null) {
				if (at !== null) { v.focusPane(at); }
				v.sendTo(h, { kind: CommandKind.ToggleZoom });
			}
		},
		AppCommandKind.MoveDivider => {
			const h = v.hostOf(c.host);
			if (h !== null) {
				v.sendTo(h, { kind: CommandKind.MoveDivider, pane: c.pane, axis: c.axis, by: c.by });
			}
		},
		AppCommandKind.NewSession => {
			const h = v.hostOf(c.host ?? v.shownHost().id);
			if (h !== null) {
				v.show(h.id);
				v.sendTo(h, { kind: CommandKind.NewSession, name: c.name });
			}
		},
		AppCommandKind.SelectSession => {
			const h = v.hostOf(c.session.host);
			if (h !== null) {
				if (!(h.id == v.shown())) {
					v.show(h.id);
					v.redraw();
				}
				v.sendTo(h, {
					kind: CommandKind.SelectSession, session: c.session.session,
				});
			}
		},
		AppCommandKind.SyncSession => { v.syncSession(c.session); },
		AppCommandKind.ToggleLayoutNode => {
			v.tweakLayout("layout.toggle", hideLayoutNode(v.layoutRoot(), v.layoutTweaks(), c.id, null));
		},
		AppCommandKind.ShowLayoutNode => {
			v.tweakLayout(c.shown ? "layout.show" : "layout.hide", hideLayoutNode(v.layoutRoot(), v.layoutTweaks(), c.id, !c.shown));
		},
		AppCommandKind.SelectLayoutChild => {
			v.tweakLayout("layout.select", selectLayoutChild(v.layoutRoot(), v.layoutTweaks(), c.stack, c.child));
		},
		AppCommandKind.ResizeLayoutNode => {
			v.tweakLayout("layout.resize", resizeLayoutNode(v.layoutRoot(), v.layoutTweaks(), c.id, c.px, c.weight));
		},
		AppCommandKind.RenameSession => {
			const h = v.hostOf(c.session.host);
			if (h !== null) {
				v.sendTo(h, {
					kind: CommandKind.RenameSession,
					session: c.session.session, name: c.name,
				});
			}
		},
		AppCommandKind.NewTab => { v.newTabOn(c.host ?? v.shownHost().id); },
		AppCommandKind.CloseTab => { v.askCloseTab(); },
		AppCommandKind.CloseTabAt => { v.askCloseTab(c.tab); },
		AppCommandKind.SelectTab => { v.selectTab(c.tab); },
		AppCommandKind.GotoTab => { v.gotoTab(c.index); },
		AppCommandKind.CycleTab => { v.cycleTab(c.by); },
		AppCommandKind.MoveTab => { v.send({ kind: CommandKind.MoveTab, by: c.by }); },
		AppCommandKind.RenameTab => {
			const h = v.shownHost();
			const tab = h.w.active;
			if (tab !== null) {
				v.run({ kind: AppCommandKind.BeginTabRename,
					tab: { host: h.id, tab: tab } });
			}
		},
		AppCommandKind.BeginTabRename => {
			const tab = v.renameTarget(c.tab);
			if (tab !== null) {
				v.setTabRename({ ...c.tab, title: tab.title ?? "" });
			}
		},
		AppCommandKind.SetTabTitle => {
			const h = v.hostOf(c.tab.host);
			if (h !== null && live(h) &&
				h.w.tabs.some((t: Tab): boolean => t.id == c.tab.tab)) {
				v.sendTo(h, { kind: CommandKind.RenameTab, tab: c.tab.tab,
					title: c.title == "" ? null : c.title });
				v.setTabRename(null);
				v.redraw();
			}
		},
		AppCommandKind.CancelTabRename => {
			v.setTabRename(null);
			v.redraw();
		},
		AppCommandKind.ToggleSidebar => { v.toggleSidebar(); },
		AppCommandKind.ResizeSidebar => { v.resizeSidebar(c.cols); },
		AppCommandKind.PickHost => { v.askHost(); },
		AppCommandKind.AddHost => { v.askNewHost(); },
		AppCommandKind.RemoveHost => { v.askRemoveHost(); },
		AppCommandKind.ChooseHost => { v.hostPicked(c.host); },
		AppCommandKind.SubmitHost => {
			const refusal = v.addHost(c.label, c.address);
			v.hostDialog.setError(refusal);
			if (refusal == "") { v.hostDialogShut(); }
		},
		AppCommandKind.DismissHostDialog => { v.hostDialogShut(); },
		AppCommandKind.ConfirmClose => {
			if (v.confirm.visible()) { v.confirmed(); }
		},
		AppCommandKind.CancelClose => { v.cancelled(); },
		AppCommandKind.StepHostChoice => {
			const d = v.hostDialog;
			if (d.ask() == HostAsk.Pick || d.ask() == HostAsk.Forget) {
				d.setPicked(steppedPick(d.picked(), c.by, d.choices().length as int32));
			}
		},
		AppCommandKind.EditHostLabel => {
			if (v.hostDialog.ask() == HostAsk.Add) { v.hostDialog.setLabel(c.label); }
		},
		AppCommandKind.EditHostAddress => {
			if (v.hostDialog.ask() == HostAsk.Add) { v.hostDialog.setAddress(c.address); }
		},
		AppCommandKind.FindAgent => {
			if (v.agentFinder() !== null) {
				v.agentFinderShut();
				return;
			}
			v.setAgentFinder({ filter: "",
				picked: focusedAgentAt(foundAgents(foundSessions(v.tabs(), ""))) });
		},
		AppCommandKind.FocusNextDoneAgent => {
			const next = nextDoneAgent(foundAgents(foundSessions(v.tabs(), "")));
			if (next === null) {
				v.host.report.note("focus_next_done_agent: no agent is done");
				return;
			}
			v.focusPane({ host: next.host as HostId, pane: next.agent.pane as PaneId });
		},
		AppCommandKind.FilterAgents => {
			if (v.agentFinder() !== null) { v.setAgentFinder({ filter: c.filter, picked: 0 }); }
		},
		AppCommandKind.StepAgent => {
			const f = v.agentFinder();
			if (f !== null) {
				const count = foundAgents(foundSessions(v.tabs(), f.filter)).length as int32;
				v.setAgentFinder({ ...f, picked: steppedPick(f.picked, c.by, count) });
			}
		},
		AppCommandKind.ChooseAgent => {
			v.agentFinderShut();
			v.focusPane(c.pane);
		},
		AppCommandKind.DismissAgentFinder => { v.agentFinderShut(); },
		AppCommandKind.PaneAction => {
			const at = c.pane ?? v.focusedAt();
			const p = at === null ? null : v.paneAt(at);
			if (p === null) {
				v.host.report.note(`${c.action.toString()}: no pane ${at === null ? "has the focus" : `${at.pane as int32} on host ${at.host as int32}`}`);
				return;
			}
			p.model.perform(c.action);
		},
		AppCommandKind.SwapPanes => { v.swapPane(c.pane, c.target); },
		AppCommandKind.SendText => {
			const p = v.paneAt(c.pane);
			if (p === null) {
				v.host.report.note(`send_text: no pane ${c.pane.pane as int32} on host ${c.pane.host as int32}`);
				return;
			}
			p.model.typeText(c.text);
		},
		AppCommandKind.SelectAt => {
			v.selectIn(c.pane, "select", { op: SelectOp.At, at: { row: c.row, col: c.col }, unit: c.unit });
		},
		AppCommandKind.SelectAtCursor => {
			v.selectIn(c.pane, "select_at_cursor", { op: SelectOp.AtCursor, unit: c.unit });
		},
		AppCommandKind.AdjustSelection => {
			v.selectIn(c.pane, "adjust_selection", { op: SelectOp.Adjust, step: c.step });
		},
		AppCommandKind.ClearSelection => {
			v.selectIn(c.pane, "clear_selection", { op: SelectOp.Clear });
		},
		AppCommandKind.DismissNotice => {
			const p = v.paneAt(c.pane);
			if (p !== null) { p.model.notice.dismissNotice(); }
		},
		AppCommandKind.ViewCommand => {
			const sent = v.host.viewCommand(c.view, c.command);
			if (!sent.ok) { v.host.report.note(sent.error); }
		},
	}
}

export function surface(this v: WorkspaceView): HaroSurface {
	const appState = useAppState();
	return {
		store: v.store,
		titleBar: accessor((): TitleStrip => {
			const _sized = v.layout();
			return v.host.titleBar();
		}),
		hosts: v.tabs,
		sidebarCols: accessor((): int32 => v.chrome().sidebarCols),
		sidebarLeft: accessor((): boolean => v.chrome().sidebarLeft),
		sidebarShown: v.sidebarShown,
		metrics: v.font.metrics,
		frame: accessor((): FrameView => ({
			host: v.shown(), layout: v.layout().frameLayoutView(), look: { ...v.look() }, inset: v.inset(),
			spare: v.spare(),
		})),
		closePrompt: accessor((): ClosePrompt => v.confirm.closePrompt()),
		hostDialog: accessor((): HostDialogView => v.hostDialog.hostDialogView()),
		agentFinder: accessor((): AgentFinderView | null => {
			const f = v.agentFinder();
			return f === null ? null : { ...f };
		}),
		tabRename: accessor((): TabRenameView | null => {
			const tab = v.tabRename();
			return tab === null ? null : { ...tab };
		}),
		resume: accessor((): ResumeView => {
			const _changed = v.tabs();
			const contexts = v.shownHost().contexts;
			return {
				on: v.config().agentResume,
				sessions: contexts.filter((c: PaneContext): boolean => c.resumes != "").length as int32,
			};
		}),
		window: accessor((): WindowView => ({ platform: platform, active: appState() == "active" })),
		keys: accessor((): KeyEntry[] => {
			return keyList(v.config().keybinds);
		}),
		notice: (at: HostPane): NoticeView | null => {
			const p = v.paneAt(at);
			return p === null ? null : p.model.notice.noticeView();
		},
		paneBackground: (at: HostPane): string =>
			v.paneAt(at)?.model.background() ?? v.config().background.hexOf(),
		theme: accessor((): ViewTheme => {
			const c = v.chrome();
			return {
				foreground: c.foreground,
				background: c.background,
				accent: c.accent,
				dim: c.dim,
			};
		}),
		run: (command: AppCommand): void => { v.run(command); },
	};
}

export function viewCommand(this v: WorkspaceView, named: string): void {
	const c = viewCommandNamed(named);
	if (!c.ok || c.value === null) {
		v.host.report.note(`internal: a view keybind gave ${named}, which names no view command`);
		return;
	}
	v.run(c.value);
}

export function windowAction(this v: WorkspaceView, action: Action): void {
	const c = commandOf(action);
	if (c === null) {
		v.host.report.note(`the window does not run ${action.toString()}`);
		return;
	}
	v.run(c);
}

export function begin(this v: WorkspaceView): void {
	v.begun = true;
	const h = v.primary();
	const link = h.link;
	const attached = v.attached;
	v.attached = null;
	if (link !== null && attached !== null) {
		const _attached = v.attachHost(h, link, attached);
	} else if (h.inProcess) {
		v.sendTo(h, { kind: CommandKind.NewTab });
	}
	for (const other of v.hosts) {
		if (other.link === null) { const _dialed = v.dialHost(other); }
	}
}

function adopt(h: LinkedHost, layout: Layout): void {
	h.contexts = layout.contexts.map((c: PaneContext): PaneContext => c.copied());
	h.w.sessions = layout.sessions;
	h.w.tabs = layout.tabs;
	h.w.active = layout.active;
}

function opening(this v: WorkspaceView, h: LinkedHost): WorkspaceEvent[] {
	const events: WorkspaceEvent[] = [];
	for (const tab of h.w.tabs) {
		const session = h.w.sessionWith(tab.session);
		if (session === null) { throw new Error("tab has no session"); }
		for (const p of tab.layout(session.cols, session.rows, h.w.dividerCells)) {
			events.push({
				kind: EventKind.PaneOpened,
				pane: p.pane.id,
				tab: tab.id,
				origin: p.pane.origin,
				rect: p.rect,
			});
		}
	}
	const focused = h.w.focusedPane();
	if (focused !== null) { events.push({ kind: EventKind.FocusChanged, pane: focused }); }
	return events;
}

export async function attachTo(
	this v: WorkspaceView,
	link: ServerLink,
	attached: Attached,
): Promise<void> {
	await v.attachHost(v.primary(), link, attached);
}

async function dropPanes(this v: WorkspaceView, h: LinkedHost): Promise<void> {
	h.inbox = [];
	await closeHostShells(h);
	h.panes.running = [];
	v.forgetHost(h.id);
	h.contexts = [];
	h.watches = [];
	h.w.sessions = [];
	h.w.tabs = [];
	h.w.active = null;
	if (h.id == v.shown()) { v.setLayout(emptyFrame(h.w.dividerCells)); }
	v.setTabs(v.sidebarHosts());
	flush();
}

export async function attachHost(
	this v: WorkspaceView,
	h: LinkedHost,
	link: ServerLink,
	attached: Attached,
): Promise<void> {
	if (h.panes.running.length > 0 || h.w.tabs.length > 0) { await v.dropPanes(h); }
	h.link = link;
	h.state = LinkState.Connected;
	h.reason = "";
	h.failures = 0;
	h.panes.remote = {
		screens: attached.screens,
		input: (pane: PaneId, bytes: Vec<uint8>): void => {
			if (h.paused) {
				v.holdInput(h, pane, bytes);
			} else {
				link.input(pane, bytes);
			}
		},
	};
	adopt(h, attached.layout);
	await v.applyEvents(h, v.opening(h));
	if (h.w.tabs.length == 0) {
		if (h.id == v.primary().id) { link.command({ kind: CommandKind.NewTab }); }
		v.showHosts();
	}
	link.fit(v.cols, v.rows);
	h.rttMs = null;
	h.predicting = false;
	if (h.dial !== null) { link.measure((ms: float64): void => { v.measured(h, link, ms); }); }
	link.listen(
		(ms: Message[]): void => { v.received(h, link, ms); },
		(why: string): void => { v.lost(h, link, why); },
	);
	v.resumeInput(h, link);
}

// Typing while the server restarts waits here, in order, for the next server.
function holdInput(this v: WorkspaceView, h: LinkedHost, pane: PaneId, bytes: Vec<uint8>): void {
	if (h.heldBytes + (bytes.length as int64) > MAX_HELD_INPUT_BYTES) {
		if (h.heldBytes <= MAX_HELD_INPUT_BYTES) {
			v.host.report.note(`${v.labelOf(h)}: more than ${MAX_HELD_INPUT_BYTES} bytes typed while the server restarts; the rest is dropped`);
		}
		h.heldBytes = MAX_HELD_INPUT_BYTES + 1;
		return;
	}
	h.held.push({ pane: pane, bytes: [...bytes] });
	h.heldBytes += bytes.length as int64;
}

function resumeInput(this v: WorkspaceView, h: LinkedHost, link: ServerLink): void {
	const held = h.held;
	h.held = [];
	h.heldBytes = 0;
	h.paused = false;
	for (const typed of held) {
		if (h.panes.paneOf(typed.pane) !== null) { link.input(typed.pane, typed.bytes); }
	}
}

function dropHeldInput(this v: WorkspaceView, h: LinkedHost): void {
	if (h.held.length > 0) { v.host.report.note(`${v.labelOf(h)}: what was typed while the server restarted is dropped: no server took it`); }
	h.held = [];
	h.heldBytes = 0;
	h.paused = false;
}

export async function detachPanes(this v: WorkspaceView): Promise<void> {
	const h = v.primary();
	h.link?.detach();
	h.link = null;
	h.state = LinkState.Offline;
	h.reason = "detached";
	await v.dropPanes(h);
}

function measured(this v: WorkspaceView, h: LinkedHost, link: ServerLink, ms: float64): void {
	if (h.link !== link) { return; }
	const was = latencyText(h.rttMs);
	h.rttMs = ms;
	h.predicting = predicts(v.config().remotePrediction, ms, h.predicting);
	for (const pane of h.panes.running) { pane.shell.predict(h.predicting, ms); }
	if (latencyText(ms) != was) { v.showHosts(); }
}

async function dialHost(this v: WorkspaceView, h: LinkedHost): Promise<void> {
	const dial = h.dial;
	if (dial === null || h.dialing || h.link !== null || v.quitting) { return; }
	h.dialing = true;
	h.state = LinkState.Connecting;
	v.showHosts();
	const uploading = (): void => {
		h.state = LinkState.Uploading;
		v.showHosts();
	};
	const got = await linkTo(dial, uploading, vtBuild(), v.cols, v.rows, ATTACH_TIMEOUT_MS);
	h.dialing = false;
	if (v.quitting || h.dial === null || !v.hosts.includes(h)) {
		if (got.ok) { got.value.link.detach(); }
		return;
	}
	if (got.ok) {
		v.host.report.note(`${v.labelOf(h)}: attached`);
		await v.attachHost(h, got.value.link, got.value.attached);
		return;
	}
	await v.failed(h, got.error);
}

async function failed(this v: WorkspaceView, h: LinkedHost, e: DialError): Promise<void> {
	match (e.failure) {
		Failure.Offline => { v.offline(h, e.why); },
		Failure.Refused => {
			v.dropHeldInput(h);
			v.host.report.note(`${v.labelOf(h)}: refused: ${e.why}`);
			h.state = LinkState.Refused;
			h.reason = e.why;
			v.showHosts();
		},
		Failure.Unkept => { await v.unkept(h, e); },
	}
}

async function unkept(this v: WorkspaceView, h: LinkedHost, e: DialError): Promise<void> {
	v.dropHeldInput(h);
	v.host.report.note(`${v.labelOf(h)}: no session keeping: ${e.why}`);
	await v.dropPanes(h);
	h.inProcess = true;
	h.state = LinkState.Unkept;
	h.reason = e.why;
	h.panes.remote = null;
	h.panes.launch = { ...v.launch, command: e.command, shellScripts: null, startIn: null };
	v.showHosts();
	const pending = v.pendingShow;
	if (h.id == v.primary().id || (pending !== null && pending == h.id)) {
		v.sendTo(h, { kind: CommandKind.NewTab });
	}
}

function offline(this v: WorkspaceView, h: LinkedHost, why: string): void {
	h.state = LinkState.Offline;
	h.reason = why;
	v.showHosts();
	if (h.dial === null || v.quitting) { return; }
	const delay = retryDelayMs(h.failures);
	h.failures += 1;
	v.host.report.note(`${v.labelOf(h)}: offline (${why}); trying again in ${delay} ms`);
	h.retry = setTimeout((): void => {
		h.retry = null;
		const _dialed = v.dialHost(h);
	}, delay);
}

export function retryNow(this v: WorkspaceView, h: LinkedHost): void {
	const pending = h.retry;
	if (pending !== null) { clearTimeout(pending); }
	h.retry = null;
	const _dialed = v.dialHost(h);
}

function lost(this v: WorkspaceView, h: LinkedHost, link: ServerLink | null, why: string): void {
	if (link === null || h.link !== link) { return; }
	if (h.receiving) {
		h.lostWhy = why;
		return;
	}
	h.link = null;
	link.detach();
	h.inbox = [];
	v.host.report.note(`server ${v.labelOf(h)}: ${why}`);
	if (h.dial === null) {
		v.focusedModel()?.notify(`Haro lost its server: ${why}. Close this window and open Haro again.`);
	}
	v.offline(h, why);
}

function received(this v: WorkspaceView, h: LinkedHost, link: ServerLink, ms: Message[]): void {
	if (h.link !== link) { return; }
	for (const m of ms) { h.inbox.push(m); }
	if (h.receiving) { return; }
	const _drained = v.drainInbox(h);
}

async function drainInbox(this v: WorkspaceView, h: LinkedHost): Promise<void> {
	h.receiving = true;
	const drained = h.link;
	while (h.inbox.length > 0 && !v.quitting) {
		const link = h.link;
		const batch = h.inbox;
		h.inbox = [];
		const feeds: Feed[] = [];
		for (const m of batch) {
			if (v.quitting || h.link !== link) { break; }
			if (m.kind == MessageKind.Output) {
				feeds.add(m.pane, m.seq, m.bytes);
			} else {
				v.feed(h, feeds);
				await v.receive(h, m);
			}
		}
		v.feed(h, feeds);
	}
	h.receiving = false;
	const why = h.lostWhy;
	h.lostWhy = null;
	if (why !== null) { v.lost(h, drained, why); }
}

function feed(this v: WorkspaceView, h: LinkedHost, feeds: Feed[]): void {
	if (feeds.length == 0) { return; }
	const fed: PaneId[] = [];
	for (const f of feeds) {
		const pane = h.panes.paneOf(f.pane);
		if (pane === null) {
			v.host.report.note(
				`server ${v.labelOf(h)}: output for pane ${f.pane as int32}, which this window does not show`,
			);
		} else {
			pane.shell.feed(f.first, f.last, [...f.bytes]);
			if (!fed.includes(f.pane)) { fed.push(f.pane); }
		}
	}
	feeds.length = 0;
	v.wakePanes(h, fed);
}

function wakePanes(this v: WorkspaceView, h: LinkedHost, ids: PaneId[]): void {
	if (ids.length == 0) { return; }
	v.host.stats.noteWake(performance.now());
	for (const id of ids) {
		const wake = v.hooksOf({ host: h.id, pane: id }).wake;
		if (wake !== null) { wake(); }
	}
}

async function receive(this v: WorkspaceView, h: LinkedHost, m: Message): Promise<void> {
	const parts = screenParts(m);
	if (parts !== null) {
		const layout = parts.layout;
		if (layout !== null) {
			const before = h.contexts;
			adopt(h, layout);
			markSides(h);
			v.alertAgents(h, before);
			v.markLooked();
		}
		const remote = h.panes.remote;
		const reseeded: PaneId[] = [];
		for (const s of parts.screens) {
			const pane = h.panes.paneOf(s.pane);
			if (pane !== null) {
				pane.shell.reseed(s.seed);
				reseeded.push(s.pane);
			} else if (remote !== null) {
				remote.screens.push(s);
			}
		}
		v.wakePanes(h, reseeded);
		v.follow(h);
		v.redraw();
		return;
	}
	if (m.kind == MessageKind.Event) {
		await v.applyEvents(h, [m.event]);
	} else if (m.kind == MessageKind.Exited) {
		v.exited({ host: h.id, pane: m.pane }, m.code);
	} else if (m.kind == MessageKind.Unseen) {
		h.panes.paneOf(m.pane)?.shell.hideTyping(m.unseen);
	} else if (m.kind == MessageKind.Failed) {
		v.host.report.note(`pane ${m.pane as int32}: ${m.reason}`);
		v.shellFailed(m.reason);
	} else if (m.kind == MessageKind.Refused) {
		v.lost(h, h.link, `the server refused: ${m.reason}`);
	} else if (m.kind == MessageKind.Bye) {
		v.lost(h, h.link, "the server said goodbye");
	} else if (m.kind == MessageKind.Pause) {
		h.paused = true;
		h.link?.send({ kind: MessageKind.Paused });
	} else {
		v.host.report.note(`server: a window does not take ${m.kind.toString()}`);
	}
}

test "a dropped host waits 1, 2, 4 seconds and so on before it dials again, never more than 30" {
	assert retryDelayMs(0) == 1000;
	assert retryDelayMs(1) == 2000;
	assert retryDelayMs(2) == 4000;
	assert retryDelayMs(4) == 16000;
	assert retryDelayMs(5) == 30000;
	assert retryDelayMs(40) == 30000;
}
