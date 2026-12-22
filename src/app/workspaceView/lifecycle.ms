import { accessor, createSignal } from "../../../../neon/src/core/signal";
import { createEffect } from "../../../../neon/src/core/effect";
import { flush } from "../../../../neon/src/core/runtime";
import { Cleanup } from "../../../../neon/src/core/types";
import { Config, dividerCellsOf } from "../../config/config";
import { HostId, HostPane } from "../../workspace/hosted";
import { CommandKind } from "../../workspace/workspace";
import { Attached, Dial, ServerLink } from "../../client/link";
import { openable, refusalText } from "../../term/link";
import { HaroLayout, LayoutTweak } from "../../surface/viewLayout";
import {
	AgentFinderView,
	SidebarHost,
	TabRenameView,
} from "../../surface/surface";
import { notDrawnYet } from "../shot";
import { openViewStore } from "../viewStore";
import { CellFont, open, reconfigured } from "../cellFont";
import { RunningPane } from "../panes";
import {
	ConfigChange,
	ConfigOutcome,
} from "../components/features/terminal/paneModel";
import { FrameLayout } from "../components/features/workspace/frameLayout";
import { FrameLook } from "../components/features/workspace/paneFrame";
import { PaneMenuTarget } from "../components/features/workspace/paneMenu";
import {
	ConfirmModel,
	open,
} from "../components/features/confirm/confirmModel";
import { HostDialogModel, open } from "../components/features/hosts/hostDialogModel";
import { closeWindow } from "./closing";
import { desktopFor } from "./desktop";
import { relayout } from "./fit";
import { attachHost, dialHost } from "./hostLink";
import { pushHost } from "./hostList";
import { storedTweaks } from "./layoutTweaks";
import { Chrome, chromeOf, emptyFrame, lookOf, newPaneCwdOf } from "./look";
import { focusedHooks, wakeInProcessPanes } from "./paneHooks";
import { sendTo } from "./send";
import { badgeOf } from "./sidebarHosts";
import { WindowHost, WorkspaceView, primary } from "./view";

export function openChecked(host: WindowHost, uri: string): void {
	const verdict = openable(uri);
	if (verdict.ok) {
		host.openLink(uri);
	} else {
		console.log(`haro: link refused, ${refusalText(verdict.error)}: ${uri}`);
	}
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
	const first = emptyFrame(dividerCellsOf(started));
	const [layout, setLayout] = createSignal<FrameLayout>(first);
	const [tabs, setTabs] = createSignal<SidebarHost[]>([]);
	const [paneMenu, setPaneMenu] = createSignal<PaneMenuTarget | null>(null);
	const [tabRename, setTabRename] = createSignal<TabRenameView | null>(null);
	const [agentFinder, setAgentFinder] = createSignal<AgentFinderView | null>(
		null,
	);
	const [shown, setShown] = createSignal<HostId>(0 as HostId);
	const [wanted, setWanted] = createSignal<boolean>(started.sidebarVisible);
	const [toggled, setToggled] = createSignal<boolean | null>(null);
	const [look, setLook] = createSignal<FrameLook>(lookOf(started));
	const [chrome, setChrome] = createSignal<Chrome>(chromeOf(started));
	const [inset, setInset] = createSignal<number>(started.padding);
	const [spare, setSpare] = createSignal<number>(0);
	const [config, setConfig] = createSignal<Config>(started, { equals: false });
	const [layoutTweaks, setLayoutTweaks] = createSignal<LayoutTweak[]>([]);
	const v: WorkspaceView = {
		host,
		config,
		setConfig,
		launch: {
			command,
			shellScripts,
			startIn,
			cwd: newPaneCwdOf(started),
			recording,
		},
		hosts: [],
		issuedHosts: 0,
		desktopFor,
		lookingAt: null,
		shown,
		setShown,
		pendingShow: null,
		begun: false,
		font: CellFont.open(started, host.fontFamily),
		confirm: ConfirmModel.open(),
		hostDialog: HostDialogModel.open(),
		paneMenu,
		setPaneMenu,
		tabRename,
		setTabRename,
		agentFinder,
		setAgentFinder,
		guestPopupOpen: (): boolean => false,
		layoutRoot: (): HaroLayout | null => null,
		sidebarTakesSpare: (): boolean => false,
		shot: notDrawnYet,
		layoutTweaks,
		setLayoutTweaks,
		notify: host.notify,
		openLink: (uri: string, at: HostPane): void => {
			openChecked(host, uri);
		},
		kept: [],
		store: openViewStore(host.viewStore, host.report.note),
		layout,
		setLayout,
		tabs,
		setTabs,
		sidebarShown: accessor((): boolean => toggled() ?? wanted()),
		setSidebarWanted: setWanted,
		setSidebarToggled: setToggled,
		look,
		setLook,
		chrome,
		setChrome,
		inset,
		setInset,
		areaWidth: 0,
		areaHeight: 0,
		spare,
		setSpare,
		spareMeasured: 0,
		cols: first.cols,
		rows: first.rows,
		refitAll: false,
		hooks: [],
		closing: null,
		keepsEnded: recording !== null,
		quitting: false,
		started: (first: RunningPane): void => {},
		attached,
	};
	const primary = v.pushHost(label, dial, link === null && dial === null);
	primary.link = link;
	v.setLayoutTweaks(v.storedTweaks());
	return v;
}

function reconfigure(this v: WorkspaceView, change: ConfigChange): void {
	if (change.outcome === ConfigOutcome.Refused) { return; }
	const c = change.config;
	const dragged =
		c.sidebarWidth == v.config().sidebarWidth ? v.chrome().sidebarCols : null;
	const chrome = chromeOf(c);
	v.setConfig(c);
	v.launch.cwd = newPaneCwdOf(c);
	v.setLook(lookOf(c));
	v.setChrome({ ...chrome, sidebarCols: dragged ?? chrome.sidebarCols });
	v.setInset(c.padding);
	v.setSidebarWanted(c.sidebarVisible);
	v.setSidebarToggled(null);
	for (const h of v.hosts) { h.w.dividerCells = dividerCellsOf(c); }
	flush();
	v.font.reconfigured(c, change.family);
	v.relayout();
}

function badgeAgents(this v: WorkspaceView): void {
	createEffect(
		(): int32 => badgeOf(v.tabs()),
		(count: int32, was: int32 | null): Cleanup | null => {
			if (count != (was ?? 0)) { v.host.setBadge(count); }
			return null;
		},
	);
}

export function connect(this v: WorkspaceView): void {
	v.badgeAgents();
	const events = v.host.events;
	events.onWake((): void => {
		v.wakeInProcessPanes();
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
		if (other.link === null) {
			const _dialed = v.dialHost(other);
		}
	}
}
