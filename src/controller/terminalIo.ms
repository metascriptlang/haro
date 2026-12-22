import { CellInk } from "../grid/lines";
import { Action } from "../input/bindings";
import { KeyEvent, modifierKey } from "../keys/keys";
import { Seed } from "../pty/remote";
import { Link } from "../screen/linksGrid";
import { SelectRequest } from "../select/select";
import { answer, reseeded } from "../session/session";
import {
	Vt,
	compressStep,
	compressionActivity,
	setDefaultColors,
	setPalette,
	setScrollback,
} from "../vt/vt";
import { Direction } from "../workspace/workspace";
import {
	cancel,
	clipboardAsked,
	clipboardText,
	confirm,
	drop,
} from "./clipboard";
import { Controls, Hit, holding, refit, takeAsks, typed } from "./controls";
import {
	Drained,
	Exit,
	Failure,
	IoFrame,
	IoPort,
	Settings,
	Where,
} from "./io";
import { act, closeKey, closeWindow, keyDown, keyUp } from "./keyboard";
import { Mark } from "./mark";
import {
	autoscrollTick,
	endDrag,
	pointerDown,
	pointerMove,
	pointerUp,
	rehover,
	roll,
	syncSelection,
} from "./mouse";
import { MouseButton } from "./mouseButton";
import { pendingOf } from "./pending";
import {
	Annotation,
	Decoration,
	FrameRows,
	annotate as annotateRow,
	decorate as decorateRows,
	none,
	unannotate as unannotateRow,
	undecorate as undecorateRows,
} from "./rows";
import { selectBy } from "./selectBy";
import {
	Term,
	TermError,
	drain,
	drainSlice,
	dropEffects,
	exitedAbnormally,
	shellExitCode,
	shellExitSignal,
	shutdown,
	takeOutput,
	vtOf,
} from "./term";
import { Frame, inkCursor, pumpFrame } from "./termFrame";
import {
	releaseHeldKey,
	sendFocus,
	sendInput,
	sendKey,
	sendText,
} from "./termInput";

export interface Io {
	term: Term;
	controls: Controls;
	settings: Settings | null;
	failures: Vec<Failure>;
	keyAt: float64;
	hoverSent: Link | null;
	compressedAt: uint64 | null;
}

export function open(this typeof Io, t: Term): Io {
	return {
		term: t,
		controls: Controls.open(),
		settings: null,
		failures: [],
		keyAt: -1,
		hoverSent: null,
		compressedAt: null,
	};
}

export function started(this io: Io): boolean {
	return io.term.session !== null;
}

export function fail(this io: Io, where: Where, error: TermError): void {
	io.failures.push({ where: where, error: error, started: io.started() });
}

function takeFailures(this io: Io): Vec<Failure> {
	const failures = io.failures;
	io.failures = [];
	return failures;
}

function check<T>(this io: Io, where: Where, r: Result<T, TermError>): void {
	if (!r.ok) { io.fail(where, r.error); }
}

function apply(this io: Io): void {
	const s = io.term.session;
	const settings = io.settings;
	if (s === null || settings === null) { return; }
	const vt = s.vt;
	if (!vt.setDefaultColors(settings.foreground, settings.background).ok ||
		!vt.setPalette(settings.palette).ok ||
		!vt.setScrollback(settings.scrollback).ok) {
		io.fail(Where.Settings, TermError.SettingsRefused);
	}
	if (!s.answer().ok) { io.fail(Where.Settings, TermError.SettingsRefused); }
}

export function configure(this io: Io, settings: Settings): void {
	io.settings = settings;
	io.controls.keybinds = settings.keybinds;
	io.term.keys.optionAsAlt = settings.optionAsAlt;
	io.controls.pointer.copyOnSelect = settings.copyOnSelect;
	io.apply();
}

export function fit(
	this io: Io,
	cols: int32,
	rows: int32,
	cellWidth: int32,
	cellHeight: int32,
): void {
	const started = io.started();
	const fitted = io.controls.refit(io.term, cols, rows, cellWidth, cellHeight);
	if (!fitted.ok) {
		io.fail(Where.Fit, fitted.error);
		return;
	}
	if (!started) { io.apply(); }
}

export function settleSize(this io: Io): void {
	io.check(Where.Fit, io.term.settleSize());
}

function input(
	this io: Io,
	sent: Result<boolean, TermError>,
	where: Where,
	time: float64,
): void {
	if (!sent.ok) {
		io.fail(where, sent.error);
		return;
	}
	if (!sent.value) { return; }
	if (io.keyAt < 0) { io.keyAt = time; }
	io.check(Where.Typed, io.controls.typed(io.term));
}

function rehover(this io: Io, k: KeyEvent): void {
	if (!modifierKey(k.key)) { return; }
	io.check(Where.Move, io.controls.rehover(io.term, k.mods));
}

export function key(this io: Io, k: KeyEvent, time: float64): void {
	if (io.controls.ended) { return; }
	io.rehover(k);
	const handled = io.controls.keyDown(io.term, k);
	if (!handled.ok) {
		io.fail(Where.Key, handled.error);
		return;
	}
	if (handled.value) { return; }
	io.input(io.term.sendKey(k), Where.Key, time);
}

export function keyReleased(this io: Io, k: KeyEvent): void {
	io.rehover(k);
	if (io.controls.keyUp(k)) { return; }
	io.check(Where.Key, io.term.sendKey(k));
}

export function text(this io: Io, typed: string, time: float64): void {
	if (io.controls.holding()) { return; }
	io.input(io.term.sendText(typed), Where.Text, time);
}

export function focus(this io: Io, gained: boolean): void {
	if (io.controls.ended) { return; }
	if (!gained) {
		io.controls.endDrag();
		io.check(Where.Focus, io.term.releaseHeldKey());
	}
	io.check(Where.Focus, io.term.sendFocus(gained));
}

export function press(
	this io: Io,
	button: MouseButton,
	h: Hit,
	time: float64,
): void {
	io.check(Where.Press, io.controls.pointerDown(io.term, button, h, time));
}

export function move(this io: Io, h: Hit, pressed: boolean): void {
	io.check(Where.Move, io.controls.pointerMove(io.term, h, pressed));
}

export function release(this io: Io, button: MouseButton, h: Hit): void {
	io.check(Where.Release, io.controls.pointerUp(io.term, button, h));
}

export function wheel(this io: Io, notches: float64, h: Hit): void {
	io.check(Where.Wheel, io.controls.roll(io.term, notches, h));
}

export function autoscroll(this io: Io): void {
	io.check(Where.Autoscroll, io.controls.autoscrollTick(io.term));
}

export function act(this io: Io, action: Action, text: string): void {
	io.check(Where.Action, io.controls.act(io.term, action, text));
}

export function select(this io: Io, request: SelectRequest): void {
	io.check(Where.Selection, io.controls.selectBy(io.term, request));
}

export function closeKey(this io: Io): void {
	io.check(Where.CloseKey, io.controls.closeKey(io.term));
}

export function closeWindow(this io: Io): void {
	io.controls.closeWindow();
}

export function confirmDialog(this io: Io): void {
	io.check(Where.Paste, io.controls.confirm(io.term));
}

export function cancelDialog(this io: Io): void {
	io.check(Where.Clipboard, io.controls.cancel(io.term));
}

export function pasted(this io: Io, clipboard: string): void {
	io.check(Where.Clipboard, io.controls.clipboardText(io.term, clipboard));
}

export function dropped(this io: Io, paths: string[]): void {
	io.check(Where.Paste, io.controls.drop(io.term, paths));
}

export function decorate(this io: Io, d: Decoration): void {
	io.term.decor.decorateRows(d);
}

export function undecorate(this io: Io, id: int32): void {
	io.term.decor.undecorateRows(id);
}

export function annotate(this io: Io, a: Annotation): void {
	io.term.decor.annotateRow(a);
}

export function unannotate(this io: Io, id: int32): void {
	io.term.decor.unannotateRow(id);
}

export function drain(this io: Io): void {
	io.check(Where.Output, io.term.drain());
}

export function write(this io: Io, bytes: Readonly<Span<uint8>>): void {
	io.check(Where.Text, io.term.sendInput(bytes));
}

export function drainOutput(this io: Io): Drained {
	const t = io.term;
	const drained = t.drainSlice();
	io.check(Where.Output, drained);
	t.dropEffects();
	const ended = t.ended;
	t.ended = false;
	const failures = io.takeFailures();
	return {
		output: t.takeOutput(),
		more: drained.ok && drained.value,
		exit: ended ? io.exitOf() : null,
		failures: failures,
	};
}

export function reseed(this io: Io, seed: Seed): void {
	const t = io.term;
	const s = t.session;
	if (s === null) {
		t.seed = seed;
		return;
	}
	const next = s.reseeded(seed, t.cols, t.rows, t.cellWidth, t.cellHeight);
	if (!next.ok) {
		io.fail(Where.Output, TermError.VtFailed);
		return;
	}
	t.session = next.value;
	io.apply();
}

export function shutdown(this io: Io): void {
	io.term.shutdown();
}

export function relight(this io: Io, ink: CellInk | null): FrameRows {
	const relit = io.term.inkCursor(ink);
	if (!relit.ok) {
		io.fail(Where.Cursor, relit.error);
		return FrameRows.none();
	}
	return relit.value;
}

const COMPRESS_IDLE_MS = 250;
const COMPRESS_STEP_MS = 1;

function compressionMoved(this io: Io, vt: Vt): boolean {
	const activity = vt.compressionActivity();
	if (!activity.ok) {
		io.fail(Where.Output, TermError.VtFailed);
		return false;
	}
	if (activity.value == io.compressedAt) { return false; }
	io.compressedAt = activity.value;
	return true;
}

export function compress(this io: Io): number | null {
	const vt = io.term.vtOf();
	if (vt === null) { return null; }
	if (io.compressionMoved(vt)) { return COMPRESS_IDLE_MS; }
	const pending = vt.compressStep();
	if (!pending.ok) {
		io.fail(Where.Output, TermError.VtFailed);
		return null;
	}
	return pending.value ? COMPRESS_STEP_MS : null;
}

function exitOf(this io: Io): Exit {
	const t = io.term;
	const exit: Exit = {
		code: t.shellExitCode() ?? 0,
		signal: t.shellExitSignal() ?? 0,
		abnormal: t.exitedAbnormally(),
	};
	if (exit.abnormal || exit.signal != 0) { io.controls.ended = true; }
	return exit;
}

struct Pumped {
	frame: Frame | null;
	exit: Exit | null;
	again: boolean;
	compressAfterMs: number | null;
}

function selectionDropped(this io: Io, vt: Vt): boolean {
	const dropped = io.controls.syncSelection(vt);
	io.check(Where.Selection, dropped);
	return dropped.ok && dropped.value;
}

function pump(this io: Io): Pumped {
	let got: Pumped = {
		frame: null,
		exit: null,
		again: false,
		compressAfterMs: null,
	};
	const pumped = io.term.pumpFrame(io.controls.pointer.sel);
	if (!pumped.ok) {
		io.fail(Where.Output, pumped.error);
		return got;
	}
	const held = pumped.value.held;
	const ended = pumped.value.ended;
	if (pumped.value.asked) { io.controls.clipboardAsked(); }
	got.frame = move pumped.value;
	const vt = io.term.vtOf();
	if (vt !== null) {
		if (!held) { got.again = io.selectionDropped(vt); }
		if (io.compressionMoved(vt)) { got.compressAfterMs = COMPRESS_IDLE_MS; }
	}
	if (ended) { got.exit = io.exitOf(); }
	return got;
}

function takeKeyAt(this io: Io): float64 {
	const keyAt = io.keyAt;
	io.keyAt = -1;
	return keyAt;
}

function takeMarks(this io: Io): Vec<Mark> {
	const marks = io.term.marks;
	io.term.marks = [];
	return marks;
}

export function frame(this io: Io): IoFrame {
	let pumped = io.pump();
	const c = io.controls;
	const hover = c.pointer.hover;
	const hoverChanged = hover != io.hoverSent;
	io.hoverSent = hover;
	return {
		frame: move pumped.frame,
		asks: c.takeAsks(),
		pending: pendingOf(c.held, c.reading),
		exit: pumped.exit,
		autoscroll: c.autoscroll != 0,
		again: pumped.again,
		started: io.started(),
		failures: io.takeFailures(),
		keyAt: io.takeKeyAt(),
		marks: io.takeMarks(),
		hover: hover,
		hoverChanged: hoverChanged,
		compressAfterMs: pumped.compressAfterMs,
	};
}

export function port(this io: Io): IoPort {
	return {
		configure: (settings: Settings): void => { io.configure(settings); },
		fit: (
			cols: int32,
			rows: int32,
			cellWidth: int32,
			cellHeight: int32,
		): void => { io.fit(cols, rows, cellWidth, cellHeight); },
		settleSize: (): void => { io.settleSize(); },
		drain: (): void => { io.drain(); },
		key: (k: KeyEvent, time: float64): void => { io.key(k, time); },
		keyReleased: (k: KeyEvent): void => { io.keyReleased(k); },
		text: (typed: string, time: float64): void => { io.text(typed, time); },
		focus: (gained: boolean): void => { io.focus(gained); },
		press: (button: MouseButton, h: Hit, time: float64): void => {
			io.press(button, h, time);
		},
		move: (h: Hit, pressed: boolean): void => { io.move(h, pressed); },
		release: (button: MouseButton, h: Hit): void => { io.release(button, h); },
		wheel: (notches: float64, h: Hit): void => { io.wheel(notches, h); },
		autoscroll: (): void => { io.autoscroll(); },
		act: (action: Action, text: string): void => { io.act(action, text); },
		select: (request: SelectRequest): void => { io.select(request); },
		openSides: (open: BitSet<Direction>): void => {
			io.controls.openSides = open;
		},
		closeKey: (): void => { io.closeKey(); },
		closeWindow: (): void => { io.closeWindow(); },
		confirmDialog: (): void => { io.confirmDialog(); },
		cancelDialog: (): void => { io.cancelDialog(); },
		pasted: (clipboard: string): void => { io.pasted(clipboard); },
		dropped: (paths: string[]): void => { io.dropped(paths); },
		decorate: (d: Decoration): void => { io.decorate(d); },
		undecorate: (id: int32): void => { io.undecorate(id); },
		annotate: (a: Annotation): void => { io.annotate(a); },
		unannotate: (id: int32): void => { io.unannotate(id); },
		compress: (
			done: (nextMs: number | null) => void,
			failed: (error: string) => void,
		): void => { done(io.compress()); },
		frame: (
			done: (got: IoFrame) => void,
			failed: (error: string) => void,
		): void => { done(io.frame()); },
		relight: (
			ink: CellInk | null,
			done: (rows: FrameRows) => void,
			failed: (error: string) => void,
		): void => {
			done(io.relight(ink));
		},
	};
}
