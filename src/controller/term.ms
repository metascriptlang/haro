import {
	KeyAction,
	KeyEvent,
	NO_MODS,
	heldAfter,
	keyEvent,
	releasesOf,
	withoutAltGr,
} from "../keys/keys";
import { Pty, PtyError } from "../pty/transport";
import { Replay } from "../pty/replay";
import { Seed } from "../pty/remote";
import { Session, SessionError, pumped } from "../session/session";
import { CellInk } from "../grid/lines";
import {
	Cursor,
	CursorLook,
	CursorShape,
	DesktopNotification,
	Keys,
	MouseGeometry,
	MouseAction,
	MouseInput,
	PasteError,
	Palette,
	ScrollReport,
	ShellMark,
	VtError,
	alternateScreen,
	cursor,
	scrollBottom,
	scrollReport,
	selection,
	writeText,
} from "../vt/vt";
import { Marked, Range, Selection } from "../select/select";
import {
	Decor,
	FrameError,
	FrameRows,
	Planned,
	Shown,
	empty,
	fitShown,
	planRows,
	relitRows,
} from "./rows";
import { Mark } from "./mark";
import { typed as aheadTyped } from "./predict";
import { holdsButton } from "./mouseButton";
import { copyInto } from "../pty/bytes";
import { MAX_SCREEN_BYTES } from "../server/protocol";

const BUFFER_BYTES = 65536;
const DRAIN_LIMIT = 16;
const DRAIN_BUDGET_MS: float64 = 8;
const SLICE_MS: float64 = 1;
const SLICE_BYTES: int64 = 64 * 1024;
const SLICE_READ_BYTES: int32 = 16 * 1024;
const UNCAPPED_BYTES: int64 = 0x7fffffffffffffff;
const BYTE_MAX: int32 = 255;

export enum PasteCheck {
	Checked,
	Confirmed,
}

export enum TermError {
	KeysOpenFailed,
	PtyOpenFailed,
	PtyOpenTableFull,
	PtyOpenBlankCommand,
	PtyOpenBadEnv,
	PtyOpenForkFailed,
	PtyOpenExecFailed,
	PtyOpenThreadFailed,
	SessionStartFailed,
	ResizeFailed,
	PumpFailed,
	FramePlanFailed,
	FrameCursorFailed,
	FrameLineFailed,
	FrameTintFailed,
	EncodeFailed,
	WriteFailed,
	InputBacklogged,
	PasteUnsafe,
	PasteEncodeFailed,
	PasteModeReadFailed,
	FrameLookFailed,
	EventsFailed,
	FocusFailed,
	MouseFailed,
	VtFailed,
	ClipboardUnasked,
	SettingsRefused,
	FrameRowOutOfRange,
	OutputOutOfOrder,
	NoSelection,
	SelectionOutside,
}

export converter vtFailed(e: VtError): TermError {
	return TermError.VtFailed;
}

function ptyOpenFailure(e: PtyError): TermError {
	return match (e) {
		PtyError.OpenTableFull => TermError.PtyOpenTableFull,
		PtyError.OpenBlankCommand => TermError.PtyOpenBlankCommand,
		PtyError.OpenBadEnv => TermError.PtyOpenBadEnv,
		PtyError.OpenForkFailed => TermError.PtyOpenForkFailed,
		PtyError.OpenExecFailed => TermError.PtyOpenExecFailed,
		PtyError.OpenThreadFailed => TermError.PtyOpenThreadFailed,
		PtyError.OpenFailed | PtyError.Closed | PtyError.OutOfMemory |
		PtyError.ResizeFailed | PtyError.WaitFailed | PtyError.Backlogged => TermError.PtyOpenFailed,
	};
}

export type OpenPty = (
	cols: int32,
	rows: int32,
	cellWidth: int32,
	cellHeight: int32,
) => Result<Pty, PtyError>;

export interface Term {
	open: OpenPty;
	now: () => float64;
	session: Session | null;
	keys: Keys;
	held: KeyEvent | null;
	shown: Vec<Shown>;
	decor: Decor;
	cursorInk: CellInk | null;
	buf: Vec<uint8>;
	cols: int32;
	rows: int32;
	cellWidth: int32;
	cellHeight: int32;
	alive: boolean;
	ended: boolean;
	closed: boolean;
	spawnedAt: float64;
	marks: Vec<Mark>;
	unsettled: PtySize | null;
	tee: Tee | null;
	seed: Seed | null;
	sentScroll: ScrollReport | null;
	sentSelection: Marked | null;
	sentEnds: Range | null;
}

export struct Output {
	seq: int64;
	bytes: Vec<uint8>;
	readAt: float64;
}

export interface Tee {
	next: int64;
	taken: Vec<Output>;
	pending: Vec<uint8>;
	pendingReadAt: float64;
}

export function fresh(this typeof Tee): Tee {
	return { next: 1, taken: [], pending: [], pendingReadAt: 0 };
}

function seal(this tee: Tee): void {
	if (tee.pending.length == 0) { return; }
	tee.taken.push({ seq: tee.next, bytes: move tee.pending, readAt: tee.pendingReadAt });
	tee.pending = [];
	tee.next += 1;
}

function keep(this tee: Tee, bytes: Readonly<Span<uint8>>): void {
	if (tee.pending.length + bytes.length > MAX_SCREEN_BYTES) { tee.seal(); }
	if (tee.pending.length == 0) { tee.pendingReadAt = performance.now(); }
	const at = tee.pending.length;
	tee.pending.length = at + bytes.length;
	copyInto(tee.pending, at, bytes);
}

function teed(pty: Pty, tee: Tee): Pty {
	return {
		...pty,
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => {
			const got = pty.read(buf, n);
			if (got.ok && got.value > 0) { tee.keep(buf[0..got.value]); }
			return got;
		},
	};
}

export function shownSeq(this t: Term): int64 {
	const tee = t.tee;
	if (tee === null) { return 0; }
	return tee.pending.length == 0 ? tee.next - 1 : tee.next;
}

export function takeOutput(this t: Term): Vec<Output> {
	const tee = t.tee;
	if (tee === null) { return []; }
	tee.seal();
	const taken = move tee.taken;
	tee.taken = [];
	return taken;
}

export struct PtySize {
	cols: int32;
	rows: int32;
	cellWidth: int32;
	cellHeight: int32;
}

export struct Frame {
	rows: FrameRows | null;
	cursor: Cursor | null;
	look: CursorLook;
	colors: Palette | null;
	more: boolean;
	ended: boolean;
	held: boolean;
	copied: string | null;
	asked: boolean;
	bells: int32;
	title: string | null;
	notifications: Vec<DesktopNotification>;
	shell: Vec<ShellMark>;
	scroll: ScrollReport | null;
	selection: SelectionChange | null;
}

export struct SelectionChange {
	marked: Marked | null;
	ends: Range | null;
}

const HIDDEN: CursorLook = { visible: false, shape: CursorShape.Block, blinking: false };

function idleFrame(more: boolean, ended: boolean): Frame {
	return {
		rows: null,
		cursor: null,
		look: HIDDEN,
		colors: null,
		more: more,
		ended: ended,
		held: false,
		copied: null,
		asked: false,
		bells: 0,
		title: null,
		notifications: [],
		shell: [],
		scroll: null,
		selection: null,
	};
}

export function openTerm(
	open: OpenPty,
	now: () => float64 = (): float64 => performance.now(),
): Result<Term, TermError> {
	const keys = Keys.openKeys();
	if (!keys.ok) { return Result.err(TermError.KeysOpenFailed); }
	const buf: Vec<uint8> = new Array(BUFFER_BYTES);
	return Result.ok({
		open: open,
		now: now,
		session: null,
		keys: keys.value,
		held: null,
		shown: [],
		decor: Decor.empty(),
		cursorInk: null,
		buf: buf,
		cols: 0,
		rows: 0,
		cellWidth: 0,
		cellHeight: 0,
		alive: true,
		ended: false,
		closed: false,
		spawnedAt: -1,
		marks: [],
		unsettled: null,
		tee: null,
		seed: null,
		sentScroll: null,
		sentSelection: null,
		sentEnds: null,
	});
}

export function fit(
	this t: Term,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) {
		t.marks.push({ name: "layout", at: Date.now() });
		const pty = t.open(cols, rows, cellWidth, cellHeight);
		if (!pty.ok) { return Result.err(ptyOpenFailure(pty.error)); }
		t.marks.push({ name: "spawned", at: Date.now() });
		t.spawnedAt = t.now();
		const tee = t.tee;
		const opened = tee === null ? pty.value : teed(pty.value, tee);
		const started = Session.start(opened, cols, rows, cellWidth, cellHeight, t.seed);
		t.seed = null;
		if (!started.ok) { return Result.err(TermError.SessionStartFailed); }
		t.session = started.value;
	} else {
		const sameCell = cellWidth == t.cellWidth && cellHeight == t.cellHeight;
		if (cols == t.cols && rows == t.rows && sameCell) { return Result.ok(false); }
		if (!s.resizeScreen(cols, rows, cellWidth, cellHeight).ok) {
			return Result.err(TermError.ResizeFailed);
		}
		t.unsettled = { cols: cols, rows: rows, cellWidth: cellWidth, cellHeight: cellHeight };
	}
	t.cols = cols;
	t.rows = rows;
	t.cellWidth = cellWidth;
	t.cellHeight = cellHeight;
	t.shown.fitShown(rows);
	return Result.ok(true);
}

export function settleSize(this t: Term): Result<boolean, TermError> {
	const size = t.unsettled;
	const s = t.session;
	if (size === null || s === null) { return Result.ok(false); }
	t.unsettled = null;
	if (!s.resizePty(size.cols, size.rows, size.cellWidth, size.cellHeight).ok) {
		return Result.err(TermError.ResizeFailed);
	}
	return Result.ok(true);
}

function frameFailure(error: FrameError): TermError {
	return match (error) {
		FrameError.PlanFailed => TermError.FramePlanFailed,
		FrameError.CursorFailed => TermError.FrameCursorFailed,
		FrameError.LineFailed => TermError.FrameLineFailed,
		FrameError.TintFailed => TermError.FrameTintFailed,
		FrameError.RowOutOfRange => TermError.FrameRowOutOfRange,
	};
}

export function drain(this t: Term): Result<boolean, TermError> {
	return t.drainFor(DRAIN_BUDGET_MS);
}

export function drainSlice(this t: Term): Result<boolean, TermError> {
	return t.drainFor(SLICE_MS, SLICE_BYTES, SLICE_READ_BYTES);
}

function drainFor(
	this t: Term,
	budgetMs: float64,
	budgetBytes: int64 = UNCAPPED_BYTES,
	readBytes: int32 = BUFFER_BYTES,
): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	const began = t.now();
	let bytes: int64 = 0;
	let more = false;
	for (let i = 0; i < DRAIN_LIMIT && t.alive; i++) {
		const ready = s.pty.wait(0);
		if (!ready.ok) { return Result.err(TermError.PumpFailed); }
		if (!ready.value) { break; }
		const read = s.pumped(t.buf, readBytes);
		if (!read.ok) { return Result.err(TermError.PumpFailed); }
		const alive = read.value >= 0;
		if (!alive) {
			t.alive = false;
			t.ended = true;
		}
		bytes += Math.max(0, read.value) as int64;
		more = alive && (i == DRAIN_LIMIT - 1 || bytes >= budgetBytes || t.now() - began >= budgetMs);
		if (more) { break; }
	}
	return Result.ok(more);
}

export function pumpFrame(this t: Term, owned: Selection | null = null): Result<Frame, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(idleFrame(false, false)); }
	const more = try t.drain();
	const ended = t.ended;
	const vt = s.vt;
	const held = vt.holding();
	let planned: Planned | null = null;
	let look: CursorLook = HIDDEN;
	if (!held) {
		const rows = t.shown.planRows(vt, t.cursorInk, t.decor);
		if (!rows.ok) { return Result.err(frameFailure(rows.error)); }
		const lit = vt.cursorLook();
		if (!lit.ok) { return Result.err(TermError.FrameLookFailed); }
		planned = rows.value;
		look = lit.value;
	}
	let title: string | null = null;
	if (vt.titleChanged() || vt.effects.events.metadataChanged) {
		const named = vt.title();
		if (!named.ok) { return Result.err(TermError.EventsFailed); }
		title = named.value;
	}
	const scroll = try t.scrollChange();
	const selected = try t.selectionChange(owned);
	const events = vt.takeEvents();
	const copied = vt.takeClipboard();
	const asked = vt.clipboardAsked();
	t.ended = false;
	if (planned === null) {
		return Result.ok({
			...idleFrame(more, ended),
			held: true,
			copied: copied,
			asked: asked,
			bells: events.bells,
			title: title,
			notifications: events.notifications,
			shell: events.shell,
			scroll: scroll,
			selection: selected,
		});
	}
	return Result.ok({
		rows: move planned.rows,
		cursor: planned.cursor,
		look: look,
		colors: vt.painted.palette,
		more: more,
		ended: ended,
		held: false,
		copied: copied,
		asked: asked,
		bells: events.bells,
		title: title,
		notifications: events.notifications,
		shell: events.shell,
		scroll: scroll,
		selection: selected,
	});
}

function scrollChange(this t: Term): Result<ScrollReport | null, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(null); }
	const read = s.vt.scrollReport();
	if (!read.ok) { return Result.err(TermError.VtFailed); }
	const now = read.value;
	const sent = t.sentScroll;
	if (sent !== null && sent == now) { return Result.ok(null); }
	t.sentScroll = now;
	const changed: ScrollReport | null = now;
	return Result.ok(changed);
}

function selectionChange(this t: Term, owned: Selection | null): Result<SelectionChange | null, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(null); }
	const read = s.vt.selection();
	if (!read.ok) { return Result.err(TermError.VtFailed); }
	const now = read.value;
	let ends: Range | null = now === null ? null : now.range;
	if (now !== null && owned !== null && owned.marked() == now) { ends = owned.ends(); }
	const sent = t.sentSelection;
	const sentEnds = t.sentEnds;
	const sameMarked = (now === null && sent === null) || (now !== null && sent !== null && now == sent);
	const sameEnds = (ends === null && sentEnds === null) || (ends !== null && sentEnds !== null && ends == sentEnds);
	if (sameMarked && sameEnds) { return Result.ok(null); }
	t.sentSelection = now;
	t.sentEnds = ends;
	const changed: SelectionChange | null = { marked: now, ends: ends };
	return Result.ok(changed);
}

export function predictTyped(this t: Term, bytes: Readonly<Span<uint8>>): void {
	const s = t.session;
	if (s === null || bytes.length == 0) { return; }
	const at = s.vt.cursor();
	t.decor.ahead.aheadTyped(bytes, at.ok ? at.value : null, t.cols, s.vt.painted.alternate, t.now());
}

export function inkCursor(this t: Term, ink: CellInk | null): Result<FrameRows, TermError> {
	t.cursorInk = ink;
	const s = t.session;
	if (s === null) { return Result.ok(FrameRows.none()); }
	const relit = t.shown.relitRows(s.vt, ink, t.decor);
	if (!relit.ok) { return Result.err(frameFailure(relit.error)); }
	return Result.ok(relit.value);
}

function writeFailure(error: SessionError): TermError {
	return error == SessionError.PtyBacklogged ? TermError.InputBacklogged : TermError.WriteFailed;
}

function sendBytes(this s: Session, bytes: Readonly<Span<uint8>>): Result<boolean, TermError> {
	if (bytes.length == 0) { return Result.ok(false); }
	const sent = s.send(bytes);
	if (!sent.ok) { return Result.err(writeFailure(sent.error)); }
	return Result.ok(true);
}

function sendBuffered(this t: Term, s: Session, n: int32): Result<boolean, TermError> {
	return sendBytes(s, t.buf[0..n]);
}

export function cooked(this key: KeyEvent): KeyEvent {
	when (windows) {
		return key.withoutAltGr().withNumLockApplied();
	} else {
		return key.withoutAltGr();
	}
}

function sendKeyEvent(this t: Term, s: Session, key: KeyEvent): Result<boolean, TermError> {
	const encoded = t.keys.encode(s.vt, key, t.buf);
	if (!encoded.ok) { return Result.err(TermError.EncodeFailed); }
	return t.sendBuffered(s, encoded.value);
}

export function sendKey(this t: Term, typed: KeyEvent): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	const key = typed.cooked();
	t.held = heldAfter(t.held, key);
	return t.sendKeyEvent(s, key);
}

export function tapKey(this t: Term, code: string): Result<void, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(null); }
	const press = keyEvent(KeyAction.Press, code, NO_MODS);
	try t.sendKeyEvent(s, press);
	try t.sendKeyEvent(s, { ...press, action: KeyAction.Release });
	return Result.ok(null);
}

export function releaseHeldKey(this t: Term): Result<void, TermError> {
	const s = t.session;
	const held = t.held;
	t.held = null;
	if (s === null || held === null) { return Result.ok(null); }
	for (const key of releasesOf(held)) { try t.sendKeyEvent(s, key); }
	return Result.ok(null);
}

export function sendInput(this t: Term, bytes: Readonly<Span<uint8>>): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	return s.sendBytes(bytes);
}

export function dropEffects(this t: Term): void {
	const s = t.session;
	if (s === null) { return; }
	const _events = s.vt.takeEvents();
	const _copied = s.vt.takeClipboard();
	s.vt.dropClipboardRead();
}

export function sendText(this t: Term, text: string): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	return s.sendBytes(text.asBytes());
}

const ERASE_SCROLLBACK = "\x1b[3J";
const ERASE_SCREEN = "\x1b[H\x1b[2J";
const FORM_FEED = "\x0c";

function eraseAbove(rows: int32): string {
	let out = "\x1b7\x1b[H";
	for (let i = 0; i < rows; i++) { out += "\x1b[2K\x1b[B"; }
	return out + "\x1b8";
}

export function clearScreen(this t: Term): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	const vt = s.vt;
	if (try vt.alternateScreen()) { return Result.ok(false); }
	const atPrompt = vt.effects.promptAt !== null;
	if (atPrompt) {
		vt.writeText(ERASE_SCREEN + ERASE_SCROLLBACK);
		vt.scrollBottom();
		try t.sendText(FORM_FEED);
		return Result.ok(true);
	}
	vt.writeText(ERASE_SCROLLBACK);
	vt.scrollBottom();
	const at = try vt.cursor();
	if (at !== null) { vt.writeText(eraseAbove(at.y)); }
	return Result.ok(true);
}

export function sendPaste(
	this t: Term,
	text: string,
	check: PasteCheck,
): Result<void, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(null); }
	const bytes = s.vt.pasteBytes(text, check == PasteCheck.Confirmed);
	if (!bytes.ok) {
		return Result.err(match (bytes.error) {
			PasteError.Unsafe => TermError.PasteUnsafe,
			PasteError.EncodeFailed => TermError.PasteEncodeFailed,
			PasteError.ModeReadFailed => TermError.PasteModeReadFailed,
		});
	}
	try s.sendBytes(bytes.value);
	return Result.ok(null);
}

export function sendFocus(this t: Term, gained: boolean): Result<void, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(null); }
	const n = s.vt.focusReport(gained, t.buf);
	if (!n.ok) { return Result.err(TermError.FocusFailed); }
	try t.sendBuffered(s, n.value);
	return Result.ok(null);
}

export function sendMouse(
	this t: Term,
	e: MouseInput,
	g: MouseGeometry,
): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	const held = e.action != MouseAction.Release && holdsButton(e.button);
	const n = s.vt.mouseReport(e, g, held, t.buf);
	if (!n.ok) { return Result.err(TermError.MouseFailed); }
	return t.sendBuffered(s, n.value);
}

export function sendReplies(this t: Term): Result<void, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(null); }
	const sent = s.sendReplies();
	if (!sent.ok) { return Result.err(writeFailure(sent.error)); }
	return Result.ok(null);
}

export function shutdown(this t: Term): void {
	if (t.closed) { return; }
	t.closed = true;
	const s = t.session;
	if (s !== null) {
		s.close();
		t.session = null;
	}
	t.keys.freeKeys();
}

export function busy(this t: Term): boolean {
	const s = t.session;
	if (s === null) { return false; }
	return s.pty.busy();
}

export function foreground(this t: Term): string[] {
	const s = t.session;
	return s === null ? [] : s.pty.foreground();
}

export const ABNORMAL_EXIT_MS: float64 = 250;

export function exitedAbnormally(this t: Term): boolean {
	const code = t.shellExitCode();
	return code !== null && code != 0 && t.now() - t.spawnedAt <= ABNORMAL_EXIT_MS;
}

export function shellExitCode(this t: Term): int32 | null {
	const s = t.session;
	if (s === null) { return null; }
	return s.pty.exitCode();
}

export function shellExitSignal(this t: Term): int32 | null {
	const s = t.session;
	if (s === null) { return null; }
	return s.pty.exitSignal();
}

export function exitCodeText(code: int32): string {
	if (code >= 0 && code <= BYTE_MAX) { return `${code}`; }
	const status = code as uint32;
	return `${status} (0x${status.toString(16).padStart(8, "0")})`;
}

test "an exit code past a byte reads as the unsigned status with its hex, as Windows reports one" {
	assert exitCodeText(0) == "0";
	assert exitCodeText(127) == "127";
	assert exitCodeText(-1073741510) == "3221225786 (0xc000013a)";
	assert exitCodeText(-1) == "4294967295 (0xffffffff)";
	assert exitCodeText(259) == "259 (0x00000103)";
}

test "a drain stops after its time budget and reports more, so a key queued behind it is served between chunks" {
	const replay = Replay.ofText("x".repeat(BUFFER_BYTES * 3));
	const opened = openTerm((cols: int32, rows: int32): Result<Pty, PtyError> => {
		return Result.ok(replay.toPty());
	});
	assert opened.ok;
	if (opened.ok) {
		const t = opened.value;
		assert t.fit(20, 3).ok;
		let calls = 0;
		let more = true;
		while (more && calls < 100) {
			const drained = t.drainFor(0);
			assert drained.ok;
			more = drained.ok && drained.value;
			calls += 1;
		}
		assert calls >= 3;
		assert !more;
		t.shutdown();
	}
}

function exitingWith(code: int32): Pty {
	const base = Replay.ofText("boom").toPty();
	return { ...base, exitCode: (): int32 | null => { return code; } };
}

test "a shell that fails as it starts ended abnormally; a clean or a late exit did not" {
	for (const code of [1, 0]) {
		let at: float64 = 0;
		const opened = openTerm((cols: int32, rows: int32): Result<Pty, PtyError> => {
			return Result.ok(exitingWith(code));
		}, (): float64 => { return at; });
		assert opened.ok;
		if (opened.ok) {
			const t = opened.value;
			assert t.fit(20, 3).ok;
			assert t.exitedAbnormally() == (code != 0);
			at += ABNORMAL_EXIT_MS + 1;
			assert !t.exitedAbnormally();
			t.shutdown();
		}
	}
}

interface Resizes {
	count: int32;
	cols: int32;
	rows: int32;
}

test "a burst of resizes reflows the screen at once and reaches the pty once, at the last size, when settled" {
	const seen: Resizes = { count: 0, cols: 0, rows: 0 };
	const opened = openTerm((cols: int32, rows: int32): Result<Pty, PtyError> => {
		return Result.ok({
			...Replay.ofText("").toPty(),
			resize: (c: int32, r: int32, w: int32, h: int32): Result<void, PtyError> => {
				seen.count += 1;
				seen.cols = c;
				seen.rows = r;
				return Result.ok(null);
			},
		});
	});
	assert opened.ok;
	if (opened.ok) {
		const t = opened.value;
		assert t.fit(20, 3).ok;
		assert t.fit(30, 4).ok;
		assert t.fit(40, 6).ok;
		assert seen.count == 0;
		assert t.shown.length == 6;
		const settled = t.settleSize();
		assert settled.ok && settled.value;
		assert seen.count == 1 && seen.cols == 40 && seen.rows == 6;
		const again = t.settleSize();
		assert again.ok && !again.value;
		assert seen.count == 1;
		t.shutdown();
	}
}

test "a teed term hands out one Output per drain, the drain's reads joined in seq order, while its screen still parses the same bytes" {
	const text = "x".repeat(BUFFER_BYTES * (DRAIN_LIMIT + 1)) + "\x1b]2;t\x07";
	for (const tee of [Tee.fresh(), null]) {
		const replay = Replay.ofText(text);
		const opened = openTerm((cols: int32, rows: int32): Result<Pty, PtyError> => {
			return Result.ok(replay.toPty());
		});
		assert opened.ok;
		if (opened.ok) {
			const t = opened.value;
			t.tee = tee;
			assert t.fit(20, 3).ok;
			const taken: Output[] = [];
			while (t.alive) {
				assert t.drainFor(1000).ok;
				for (const o of t.takeOutput()) { taken.push(o); }
			}
			if (tee === null) {
				assert taken.length == 0;
			} else {
				assert taken.map((o: Output): string => `${o.seq}:${o.bytes.length}`).join(" ") ==
					`1:${BUFFER_BYTES * DRAIN_LIMIT} 2:${BUFFER_BYTES + 6}`;
				let joined = "";
				for (const o of taken) { joined += o.bytes.asString(); }
				assert joined == text;
				assert t.takeOutput().length == 0;
			}
			const vt = t.session?.vt ?? null;
			assert vt !== null;
			if (vt !== null) {
				const named = vt.title();
				assert named.ok && named.value == "t";
			}
			t.shutdown();
		}
	}
}
