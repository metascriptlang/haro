import {
	startWindowDrag,
	windowTitleBarInset,
} from "../../../../neon/src/platform/ion/window";
import {
	AttentionInformational,
	CursorHand,
	CursorIbeam,
	WindowEventCloseRequested,
	getWindow,
	isMaximized,
	listen,
	maximize,
	minimize,
	notify,
	onExitRequested,
	onWake,
	onWindowEvent,
	openExternal,
	preventClose,
	preventExit,
	requestUserAttention,
	setCursor,
	setMaximizeButtonRect,
	titleBarDoubleClick,
	unmaximize,
} from "../../../../ion/src/index";
import { ionWakeLoop } from "../../../../ion/src/platform/bridge.h";
import { Dial } from "../../client/link";
import { keptHostsPath } from "../../client/hostBook";
import { sshDial } from "../../client/ssh";
import { HookPane, KeyAnswer, UNHANDLED } from "../../config/hookPane";
import {
	Hooks,
	answerKey,
	commandDone,
	prompted,
} from "../../config/hooks";
import { KeyEvent } from "../../keys/keys";
import { TitleButtons, TitleStrip } from "../../surface/surface";
import { CommandDone } from "../../vt/vt";
import {
	ConfigChange,
	HostEvents,
	KeyHook,
	ShellHook,
} from "../components/features/terminal/paneModel";
import { ConfigWatch } from "../configWatch";
import { familyList } from "../fonts";
import { noteWake } from "../stats";
import { deliver } from "../views/userViews";
import { viewStorePath } from "../viewStore";
import { WindowHost } from "../workspaceView";
import { followConfig, reloadConfig } from "./configEvents";
import { openConfigFile } from "./configFile";
import { HaroApp } from "./haroApp";
import { fail, note } from "./report";
import { WindowMarks, titleOr } from "./windowMarks";

const NOTIFICATION_ID = "haro";

function withHooks<R>(
	config: ConfigWatch,
	absent: R,
	use: (hooks: Hooks) => R,
): R {
	const hooks = config.loaded.hooks;
	return hooks === null ? absent : use(hooks);
}

function keyHookOf(config: ConfigWatch): KeyHook {
	return {
		answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> => {
			const unhandled: Result<KeyAnswer, string> = Result.ok(UNHANDLED);
			return withHooks(
				config,
				unhandled,
				(hooks: Hooks): Result<KeyAnswer, string> => hooks.answerKey(pane, k),
			);
		},
	};
}

function shellHookOf(config: ConfigWatch): ShellHook {
	return {
		prompted: (pane: HookPane, at: int32): Result<void, string> =>
			withHooks(
				config,
				Result.ok(null),
				(hooks: Hooks): Result<void, string> => hooks.prompted(pane, at),
			),
		commandDone: (pane: HookPane, done: CommandDone): Result<void, string> =>
			withHooks(
				config,
				Result.ok(null),
				(hooks: Hooks): Result<void, string> => hooks.commandDone(pane, done),
			),
	};
}

function hostEvents(app: HaroApp): HostEvents {
	return {
		onWake: (handler: () => void): void => {
			onWake((): void => {
				app.stats.noteWake(performance.now());
				handler();
			});
		},
		onMenu: (handler: (id: string) => void): void => {
			listen((name: string, id: string): void => {
				if (name == "menu.click") {
					handler(id);
				}
			});
		},
		onCloseRequest: (handler: () => void): void => {
			onWindowEvent((label: string, eventType: int32): void => {
				if (eventType != WindowEventCloseRequested) {
					return;
				}
				preventClose();
				handler();
			});
			onExitRequested((): void => {
				preventExit();
				handler();
			});
		},
		onConfig: (handler: (change: ConfigChange) => void): void => {
			followConfig(app, handler);
		},
	};
}

// macOS keeps its own buttons in the strip; elsewhere the strip is empty, and
// it has no height where the desktop gives the window no title bar at all.
function buttonsIn(height: float64): TitleButtons {
	when (macos) {
		return TitleButtons.None;
	} else {
		const win = getWindow("main");
		if (win === null || height <= 0) { return TitleButtons.None; }
		return isMaximized(win) ? TitleButtons.Restore : TitleButtons.Maximize;
	}
}

export function windowHost(app: HaroApp, quit: () => void): WindowHost {
	const marks = new WindowMarks();
	marks.lendToViews();
	return {
		titleBar: (): TitleStrip => {
			const strip = windowTitleBarInset();
			return {
				height: strip.height,
				leading: strip.leading,
				buttons: buttonsIn(strip.height),
			};
		},
		startWindowDrag: (): void => {
			startWindowDrag();
		},
		titleBarDoubleClick: (): void => {
			const win = getWindow("main");
			if (win !== null) {
				titleBarDoubleClick(win);
			}
		},
		minimizeWindow: (): void => {
			const win = getWindow("main");
			if (win !== null) {
				minimize(win);
			}
		},
		toggleMaximizeWindow: (): void => {
			const win = getWindow("main");
			if (win === null) { return; }
			if (isMaximized(win)) {
				unmaximize(win);
			} else {
				maximize(win);
			}
		},
		placeMaximizeButton: (
			x: float64,
			y: float64,
			width: float64,
			height: float64,
		): void => {
			const win = getWindow("main");
			if (win === null) { return; }
			const left = Math.round(x) as int32;
			const top = Math.round(y) as int32;
			setMaximizeButtonRect(
				win, left, top,
				Math.round(x + width) as int32 - left,
				Math.round(y + height) as int32 - top,
			);
		},
		setTitle: (title: string, belled: boolean): void => {
			marks.setTitle(title, belled);
		},
		notify: (title: string, body: string, silent: boolean): void => {
			notify(titleOr(title), body, NOTIFICATION_ID, silent);
		},
		openLink: (uri: string): void => {
			openExternal(uri);
		},
		attention: (): void => {
			const win = getWindow("main");
			if (win !== null) {
				requestUserAttention(win, AttentionInformational);
			}
		},
		ring: (file: string | null): void => {
			marks.ring(file);
		},
		setBadge: (count: int32): void => {
			marks.setBadge(count);
		},
		setHand: (on: boolean): void => {
			const win = getWindow("main");
			if (win !== null) {
				setCursor(win, on ? CursorHand : CursorIbeam);
			}
		},
		openConfig: (): void => {
			openConfigFile(app.config.file);
		},
		reloadConfig: (): void => {
			reloadConfig(app);
		},
		viewCommand: (view: string, command: string): Result<void, string> =>
			app.views.deliver(view, command),
		quit,
		wake: (): void => {
			ionWakeLoop();
		},
		report: { note: note, fail: fail },
		timing: {
			clock: (): float64 => performance.now(),
			schedule: (run: () => void): void => {
				app.frames.schedule(run);
			},
		},
		keyHook: keyHookOf(app.config),
		shellHook: shellHookOf(app.config),
		events: hostEvents(app),
		stats: app.stats,
		fontFamily: familyList(app.config.loaded.faces).join(", "),
		hostBook: {
			path: keptHostsPath(),
			dial: (address: string): Dial => sshDial(address),
		},
		viewStore: viewStorePath(),
	};
}
