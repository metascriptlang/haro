import {
	installClipboardServices,
} from "../../../../../../neon/src/api/clipboardServices";
import { flush } from "../../../../../../neon/src/core/runtime";
import { accessor } from "../../../../../../neon/src/core/signal";
import { NeonEvent, neonEvent } from "../../../../../../neon/src/render/event";
import { Config, defaults } from "../../../../config/config";
import { HookPane, KeyAnswer, UNHANDLED } from "../../../../config/hookPane";
import { Io, open, port } from "../../../../controller/terminalIo";
import { Term, TermError } from "../../../../controller/term";
import { exiting, onPty } from "../../../../controller/terminalRig";
import { Action } from "../../../../input/bindings";
import { KeyEvent } from "../../../../keys/keys";
import { Replay } from "../../../../pty/replay";
import { Pty, PtyError } from "../../../../pty/transport";
import { CommandDone } from "../../../../vt/vt";
import { View, fitRows, open } from "../../../frame";
import { Stats, empty } from "../../../stats";
import { CellMetrics } from "../../ui/cellText";
import { NoticeModel, open } from "../notice/noticeModel";
import { PasteDialogModel, open } from "../paste/pasteDialogModel";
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
	open,
} from "./paneModel";
import { refresh } from "./paneRefresh";

export interface Calls {
	fatal: string;
	noted: string;
	title: string;
	titleBelled: boolean;
	notified: string;
	closed: int32;
	attentions: int32;
	hand: boolean;
	handSets: int32;
	opened: int32;
	reloaded: int32;
	exits: string;
	actions: string;
	changes: int32;
	stops: int32;
}

export function noCalls(): Calls {
	return {
		fatal: "",
		noted: "",
		title: "",
		titleBelled: false,
		notified: "",
		closed: 0,
		attentions: 0,
		hand: false,
		handSets: 0,
		opened: 0,
		reloaded: 0,
		exits: "",
		actions: "",
		changes: 0,
		stops: 0,
	};
}

export function desktopFor(calls: Calls): Desktop {
	return {
		setTitle: (title: string, belled: boolean): void => {
			calls.title = title;
			calls.titleBelled = belled;
		},
		notify: (title: string, body: string): void => {
			calls.notified += `${title}|${body}\n`;
		},
		openLink: (uri: string): void => {},
		attention: (): void => { calls.attentions += 1; },
		setHand: (on: boolean): void => {
			calls.hand = on;
			calls.handSets += 1;
		},
		exited: (code: int32): void => { calls.exits += `${code} `; },
		windowAction: (action: Action): void => {
			calls.actions += `${action.toString()} `;
			match (action) {
				Action.OpenConfig => { calls.opened += 1; },
				Action.ReloadConfig => { calls.reloaded += 1; },
				Action.CloseWindow => { calls.closed += 1; },
				_ => {},
			}
		},
		viewCommand: (named: string): void => {
			calls.actions += `view ${named} `;
		},
		looking: (on: boolean): void => {},
		stoppingKey: (): void => { calls.stops += 1; },
		stateChanged: (): void => { calls.changes += 1; },
	};
}

export const TEST_METRICS: CellMetrics = {
	fontSize: accessor((): number => 14),
	fontFamily: accessor((): string => ""),
	cellWidth: accessor((): number => 0),
	rowHeight: accessor((): number => 0),
};

export function reportFor(calls: Calls): Report {
	return {
		note: (message: string): void => { calls.noted += `${message}\n`; },
		fail: (message: string): void => { calls.fatal = message; },
	};
}

export function timingAt(now: float64): Timing {
	return { clock: (): float64 => now, schedule: (run: () => void): void => {} };
}

export const NO_HOOK: KeyHook = {
	answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> =>
		Result.ok(UNHANDLED),
};

export const NO_SHELL_HOOK: ShellHook = {
	prompted: (pane: HookPane, at: int32): Result<void, string> =>
		Result.ok(null),
	commandDone: (pane: HookPane, done: CommandDone): Result<void, string> =>
		Result.ok(null),
};

export function paneWith(
	io: Io,
	calls: Calls,
	timing: Timing = timingAt(0),
	keyHook: KeyHook = NO_HOOK,
	shellHook: ShellHook = NO_SHELL_HOOK,
): PaneModel {
	const view = View.open();
	view.fitRows(io.term.shown.length as int32);
	return PaneModel.open(
		io.port(),
		view,
		desktopFor(calls),
		reportFor(calls),
		timing,
		keyHook,
		shellHook,
		TEST_METRICS,
		defaults(),
		NoticeModel.open(),
		PasteDialogModel.open(),
		Stats.empty(),
	);
}

export function paneOf(t: Term, calls: Calls): PaneModel {
	return paneWith(Io.open(t), calls);
}

export interface Scheduled {
	runs: Vec<() => void>;
}

export function timingCounting(scheduled: Scheduled): Timing {
	return {
		clock: (): float64 => 0,
		schedule: (run: () => void): void => { scheduled.runs.push(run); },
	};
}

export interface Host {
	config: ((change: ConfigChange) => void) | null;
	menu: ((id: string) => void) | null;
	closeRequest: (() => void) | null;
	wake: (() => void) | null;
}

export function hostOf(host: Host): HostEvents {
	return {
		onConfig: (handler: (change: ConfigChange) => void): void => {
			host.config = handler;
		},
		onMenu: (handler: (id: string) => void): void => { host.menu = handler; },
		onCloseRequest: (handler: () => void): void => {
			host.closeRequest = handler;
		},
		onWake: (handler: () => void): void => { host.wake = handler; },
	};
}

export function loaded(c: Config, error: string = ""): ConfigChange {
	return { outcome: ConfigOutcome.Loaded, config: c, family: "", error: error };
}

export interface Board {
	copied: Vec<string>;
	offer: string;
	reads: int32;
}

export function withClipboard(board: Board, body: () => void): void {
	installClipboardServices({
		getClipboard: async (): Promise<string> => {
			board.reads += 1;
			return board.offer;
		},
		setClipboard: (text: string): void => { board.copied.push(text); },
	});
	body();
	installClipboardServices(null);
}

export function pressed(code: string): NeonEvent {
	const e = neonEvent("keydown");
	e.code = code;
	return e;
}

export function lifted(code: string): NeonEvent {
	const e = neonEvent("keyup");
	e.code = code;
	return e;
}

export function closeAsked(this m: PaneModel): boolean {
	m.io.closeKey();
	m.refresh();
	flush();
	return m.dialog.visible();
}

export function afterExit(
	code: int32,
	signal: int32,
	lateMs: float64,
	body: (m: PaneModel, calls: Calls, io: Io) => void,
): Result<void, TermError> {
	let at: float64 = 0;
	const pty = exiting("last output", code, signal);
	return onPty(pty, (): float64 => at, 20, 3, (t: Term): void => {
		at = lateMs;
		const calls = noCalls();
		const io = Io.open(t);
		const m = paneWith(io, calls);
		m.refresh();
		body(m, calls, io);
	});
}

export interface Written {
	sent: Vec<string>;
}

export function writtenBy(w: Written, shown: string = "ready"): Pty {
	return {
		...Replay.ofText(shown).toPty(),
		write: (data: Readonly<Span<uint8>>): Result<void, PtyError> => {
			w.sent.push(data.asString());
			return Result.ok(null);
		},
		exitCode: (): int32 | null => { return null; },
	};
}
