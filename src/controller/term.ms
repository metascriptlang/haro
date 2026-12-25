import { CellInk } from "../grid/lines";
import { KeyEvent } from "../keys/keys";
import { Seed } from "../pty/remote";
import { Replay } from "../pty/replay";
import { Pty, PtyError } from "../pty/transport";
import { Marked, Range } from "../select/select";
import { Session, pumped } from "../session/session";
import { Keys, ScrollReport, Vt, VtError } from "../vt/vt";
import { Mark } from "./mark";
import { Decor, Shown, empty, fitShown } from "./rows";
import { Output, Tee, fresh, lastSeq, take, teed } from "./tee";

const BUFFER_BYTES = 65536;
const DRAIN_LIMIT = 16;
const DRAIN_BUDGET_MS: float64 = 8;
const SLICE_MS: float64 = 1;
const SLICE_BYTES: int64 = 64 * 1024;
const SLICE_READ_BYTES: int32 = 16 * 1024;
const UNCAPPED_BYTES: int64 = 0x7fffffffffffffff;
const BYTE_MAX: int32 = 255;

export enum TermError {
	KeysOpenFailed,
	PtyOpenFailed,
	PtyOpenTableFull,
	PtyOpenBlankCommand,
	PtyOpenBadEnv,
	PtyOpenForkFailed,
	PtyOpenExecFailed,
	PtyOpenThreadFailed,
	HolderSilent,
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
		PtyError.ResizeFailed | PtyError.WaitFailed |
		PtyError.Backlogged => TermError.PtyOpenFailed,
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

export function shownSeq(this t: Term): int64 {
	const tee = t.tee;
	return tee === null ? 0 : tee.lastSeq();
}

export function takeOutput(this t: Term): Vec<Output> {
	const tee = t.tee;
	return tee === null ? [] : tee.take();
}

export struct PtySize {
	cols: int32;
	rows: int32;
	cellWidth: int32;
	cellHeight: int32;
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

export function vtOf(this t: Term): Vt | null {
	const s = t.session;
	return s === null ? null : s.vt;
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
		const started = Session.start(
			opened,
			cols,
			rows,
			cellWidth,
			cellHeight,
			t.seed,
		);
		t.seed = null;
		if (!started.ok) { return Result.err(TermError.SessionStartFailed); }
		t.session = started.value;
	} else {
		const sameCell = cellWidth == t.cellWidth && cellHeight == t.cellHeight;
		if (cols == t.cols && rows == t.rows && sameCell) {
			return Result.ok(false);
		}
		if (!s.resizeScreen(cols, rows, cellWidth, cellHeight).ok) {
			return Result.err(TermError.ResizeFailed);
		}
		t.unsettled = {
			cols: cols,
			rows: rows,
			cellWidth: cellWidth,
			cellHeight: cellHeight,
		};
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
		more =
			alive &&
			(i == DRAIN_LIMIT - 1 ||
				bytes >= budgetBytes ||
				t.now() - began >= budgetMs);
		if (more) { break; }
	}
	return Result.ok(more);
}

export function dropEffects(this t: Term): void {
	const s = t.session;
	if (s === null) { return; }
	const _events = s.vt.takeEvents();
	const _copied = s.vt.takeClipboard();
	s.vt.dropClipboardRead();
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
	return (
		code !== null && code != 0 && t.now() - t.spawnedAt <= ABNORMAL_EXIT_MS
	);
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
		const opened = openTerm(
			(cols: int32, rows: int32): Result<Pty, PtyError> => {
				return Result.ok(exitingWith(code));
			},
			(): float64 => { return at; },
		);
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
			resize: (c: int32, r: int32, w: int32, h: int32): Result<
				void,
				PtyError
			> => {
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
		const opened = openTerm(
			(cols: int32, rows: int32): Result<Pty, PtyError> => {
				return Result.ok(replay.toPty());
			},
		);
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
				assert taken
					.map((o: Output): string => `${o.seq}:${o.bytes.length}`)
					.join(" ") == `1:${BUFFER_BYTES * DRAIN_LIMIT} 2:${BUFFER_BYTES + 6}`;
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
