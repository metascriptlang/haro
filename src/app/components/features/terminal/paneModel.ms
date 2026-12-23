import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { ViewHandle } from "../../../../../../neon/src/components/primitives";
import { Config } from "../../../../config/config";
import { HookPane, KeyAnswer } from "../../../../config/hookPane";
import { Exit, IoPort, settingsOf } from "../../../../controller/io";
import { FrameRows } from "../../../../controller/rows";
import { CellInk } from "../../../../grid/lines";
import { Action } from "../../../../input/bindings";
import { KeyEvent } from "../../../../keys/keys";
import { Marked, Range } from "../../../../select/select";
import {
	CommandDone,
	MouseGeometry,
	ScrollReport,
	geometryOf,
} from "../../../../vt/vt";
import { hexOf } from "../../../colorText";
import { View, repaintCursor } from "../../../frame";
import { Stats } from "../../../stats";
import { closeCursor, useEffects } from "../../content/cursor";
import { CursorModel, open } from "../../content/cursorModel";
import { PreeditModel, open } from "../../content/preedit";
import { CellMetrics } from "../../ui/cellText";
import { NoticeModel, noticeCols, showNotice } from "../notice/noticeModel";
import { PasteDialogModel } from "../paste/pasteDialogModel";

export interface Desktop {
	setTitle: (title: string, belled: boolean) => void;
	notify: (title: string, body: string) => void;
	openLink: (uri: string) => void;
	attention: () => void;
	setHand: (on: boolean) => void;
	exited: (code: int32) => void;
	windowAction: (action: Action) => void;
	viewCommand: (named: string) => void;
	looking: (on: boolean) => void;
	stoppingKey: () => void;
	stateChanged: () => void;
}

export interface Report {
	note: (message: string) => void;
	fail: (message: string) => void;
}

export interface Timing {
	clock: () => float64;
	schedule: (run: () => void) => void;
}

export enum ConfigOutcome {
	Loaded,
	Refused,
}

export struct ConfigChange = match (outcome: ConfigOutcome) {
	ConfigOutcome.Loaded => { config: Config, family: string, error: string },
	ConfigOutcome.Refused => { error: string },
};

export interface KeyHook {
	answer: (pane: HookPane, k: KeyEvent) => Result<KeyAnswer, string>;
}

export interface ShellHook {
	prompted: (pane: HookPane, at: int32) => Result<void, string>;
	commandDone: (pane: HookPane, done: CommandDone) => Result<void, string>;
}

export interface HostEvents {
	onWake: (handler: () => void) => void;
	onMenu: (handler: (id: string) => void) => void;
	onCloseRequest: (handler: () => void) => void;
	onConfig: (handler: (change: ConfigChange) => void) => void;
}

export interface PaneModel {
	io: IoPort;
	view: View;
	desktop: Desktop;
	report: Report;
	timing: Timing;
	keyHook: KeyHook;
	shellHook: ShellHook;
	stats: Stats;
	started: Config;
	title: string;
	belled: boolean;
	shellStarted: boolean;
	ended: Exit | null;
	autoscrolling: boolean;
	cols: int32;
	rows: int32;
	notice: NoticeModel;
	dialog: PasteDialogModel;
	metrics: CellMetrics;
	left: Accessor<number>;
	setLeft: Setter<number>;
	top: Accessor<number>;
	setTop: Setter<number>;
	background: Accessor<string>;
	setBackground: Setter<string>;
	foreground: Accessor<string>;
	setForeground: Setter<string>;
	cursor: CursorModel;
	preedit: PreeditModel;
	grid: ViewHandle | null;
	holdTimer: number | null;
	scrollTimer: number | null;
	compressTimer: number | null;
	sizeTimer: number | null;
	closed: boolean;
	decorations: int32;
	mouseGeometry: MouseGeometry;
	layoutWidth: number;
	scroll: ScrollReport | null;
	selected: Marked | null;
	reaching: Range | null;
	named: string;
}

export function open(
	this typeof PaneModel,
	io: IoPort,
	view: View,
	desktop: Desktop,
	report: Report,
	timing: Timing,
	keyHook: KeyHook,
	shellHook: ShellHook,
	metrics: CellMetrics,
	started: Config,
	notice: NoticeModel,
	dialog: PasteDialogModel,
	stats: Stats,
): PaneModel {
	const [left, setLeft] = createSignal<number>(0);
	const [top, setTop] = createSignal<number>(0);
	const [background, setBackground] = createSignal<string>(
		started.background.hexOf(),
	);
	const [foreground, setForeground] = createSignal<string>(
		started.foreground.hexOf(),
	);
	io.configure(started.settingsOf());
	const pane: PaneModel = {
		io: io,
		view: view,
		desktop: desktop,
		report: report,
		timing: timing,
		keyHook: keyHook,
		shellHook: shellHook,
		stats: stats,
		started: started,
		title: "",
		belled: false,
		shellStarted: false,
		ended: null,
		autoscrolling: false,
		cols: 0,
		rows: 0,
		notice: notice,
		dialog: dialog,
		metrics: metrics,
		left: left,
		setLeft: setLeft,
		top: top,
		setTop: setTop,
		background: background,
		setBackground: setBackground,
		foreground: foreground,
		setForeground: setForeground,
		cursor: CursorModel.open(
			metrics,
			left,
			top,
			started.foreground,
			(ink: CellInk | null): void => {
				io.relight(
					ink,
					(rows: FrameRows): void => { view.repaintCursor(rows); },
					(error: string): void => { report.note(`cursor: ${error}`); },
				);
			},
		),
		preedit: PreeditModel.open(),
		grid: null,
		holdTimer: null,
		scrollTimer: null,
		compressTimer: null,
		sizeTimer: null,
		closed: false,
		decorations: 0,
		mouseGeometry: geometryOf(1, 1, 1, 1),
		layoutWidth: 0,
		scroll: null,
		selected: null,
		reaching: null,
		named: "",
	};
	pane.cursor.useEffects(started.cursor);
	return pane;
}

export function closePane(this m: PaneModel): void {
	m.closed = true;
	const timers = [
		m.holdTimer,
		m.scrollTimer,
		m.compressTimer,
		m.sizeTimer,
	];
	for (const timer of timers) {
		if (timer !== null) { clearTimeout(timer); }
	}
	m.holdTimer = null;
	m.scrollTimer = null;
	m.compressTimer = null;
	m.sizeTimer = null;
	m.cursor.closeCursor();
}

export function notify(this m: PaneModel, text: string): void {
	const cols = noticeCols(m.layoutWidth, 0, m.metrics.cellWidth());
	m.notice.showNotice(text, cols);
}
