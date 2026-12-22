import { exit } from "std/process";
import { ScopeFrame } from "../../../../neon/src/devtools/scope";
import {
	DesktopOptions,
	desktopOptions,
	runWindow,
} from "../../../../neon/src/platform/ion/window";
import { NeonNode } from "../../../../neon/src/render/node";
import { ionWakeLoop } from "../../../../ion/src/platform/bridge.h";
import { Dial, Linked } from "../../client/link";
import {
	WindowControl,
	listenWindow,
	windowPid,
	windowSocket,
} from "../../command/windowControl";
import { WindowReply, WindowStatus } from "../../command/windowWire";
import { ptySetWake } from "../../pty/nativePty.h";
import { App } from "../app";
import { familyList, registerFallbacks } from "../fonts";
import { RunningPane } from "../panes";
import { shotReply } from "../shot";
import { logStatsEverySecond } from "../statsLog";
import {
	WorkspaceView,
	addHosts,
	closeShells,
	open,
	surface,
} from "../workspaceView";
import { useOptionAsAlt } from "./configEvents";
import { hasFlag } from "./flags";
import { HaroApp } from "./haroApp";
import { showMenuBar } from "./menuBar";
import { APP_TITLE, fail, note } from "./report";
import { windowHost } from "./windowHost";

const WINDOW_WIDTH: int32 = 960;
const WINDOW_HEIGHT: int32 = 600;

export interface Shell {
	command: string;
	startIn: string | null;
	scripts: string | null;
	recording: string | null;
}

export const NO_SHELL: Shell = {
	command: "",
	startIn: null,
	scripts: null,
	recording: null,
};

export interface Server {
	linked: Linked | null;
	dial: Dial | null;
	label: string;
	remotes: boolean;
}

const IN_PROCESS: Server = {
	linked: null,
	dial: null,
	label: "",
	remotes: false,
};

export type Started = (v: WorkspaceView, first: RunningPane) => void;

function listenFor(view: WorkspaceView): WindowControl {
	const shown = view.surface();
	const listening = listenWindow(windowSocket(windowPid()), {
		status: (): WindowStatus => ({
			pid: windowPid(),
			hosts: shown.hosts(),
			sidebarCols: shown.sidebarCols(),
			frame: shown.frame(),
			theme: shown.theme(),
			closePrompt: shown.closePrompt().visible,
			hostDialog: shown.hostDialog(),
		}),
		run: shown.run,
		shot: (path: string, done: (reply: WindowReply) => void): void => {
			view.app.shot((got: Result<ScopeFrame, string>): void => {
				done(shotReply(path, got));
			});
		},
	});
	if (!listening.ok) {
		fail(listening.error);
	}
	return listening.value;
}

function openWorkspace(
	app: HaroApp,
	quit: () => void,
	shell: Shell,
	server: Server,
): WorkspaceView {
	const config = app.config.loaded.config;
	const view = WorkspaceView.open(
		windowHost(app, quit),
		config,
		shell.command,
		shell.scripts,
		shell.startIn,
		shell.recording,
		server.linked?.link ?? null,
		server.linked?.attached ?? null,
		server.dial,
		server.label,
	);
	if (server.remotes) {
		view.addHosts(config.remoteHosts);
	}
	return view;
}

function windowOptions(app: HaroApp): DesktopOptions {
	const families = familyList(app.config.loaded.faces);
	return {
		...desktopOptions(APP_TITLE, WINDOW_WIDTH, WINDOW_HEIGHT),
		titleBar: "overlay",
		font: families[0],
		fontFamily: families.join(", "),
	};
}

export async function openWindow(
	app: HaroApp,
	shell: Shell,
	started: Started,
	server: Server = IN_PROCESS,
): Promise<int32> {
	registerFallbacks();
	ptySetWake(ionWakeLoop);
	let control: WindowControl | null = null;
	const quit = (): void => {
		control?.close();
		exit(0);
	};
	const view = openWorkspace(app, quit, shell, server);
	view.started = (first: RunningPane): void => {
		started(view, first);
	};
	if (hasFlag("--stats")) {
		logStatsEverySecond(app.frames.pace, app.stats);
	}
	const menu = showMenuBar();
	if (!menu.ok) {
		fail(menu.error);
	}
	useOptionAsAlt(app.config.loaded.config);
	control = listenFor(view);
	try {
		return runWindow(windowOptions(app), (): NeonNode => App(view, app.views));
	} finally {
		const active = control;
		control = null;
		active?.close();
		note("the window closed");
		await view.closeShells();
	}
}
