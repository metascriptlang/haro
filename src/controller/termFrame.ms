import { CellInk } from "../grid/lines";
import { Marked, Range, Selection } from "../select/select";
import {
	Cursor,
	CursorLook,
	CursorShape,
	DesktopNotification,
	Palette,
	ScrollReport,
	ShellMark,
	Vt,
	cursor,
	scrollReport,
	selection,
} from "../vt/vt";
import { typed as aheadTyped } from "./predict";
import { FrameError, FrameRows, planRows, relitRows } from "./rows";
import { Term, TermError, drain, vtFailed } from "./term";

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

const HIDDEN: CursorLook = {
	visible: false,
	shape: CursorShape.Block,
	blinking: false,
};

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

function frameFailure(error: FrameError): TermError {
	return match (error) {
		FrameError.PlanFailed => TermError.FramePlanFailed,
		FrameError.CursorFailed => TermError.FrameCursorFailed,
		FrameError.LineFailed => TermError.FrameLineFailed,
		FrameError.TintFailed => TermError.FrameTintFailed,
		FrameError.RowOutOfRange => TermError.FrameRowOutOfRange,
	};
}

function changedTitle(vt: Vt): Result<string | null, TermError> {
	const changed = vt.titleChanged() || vt.effects.events.metadataChanged;
	if (!changed) { return Result.ok(null); }
	const named = vt.title();
	if (!named.ok) { return Result.err(TermError.EventsFailed); }
	const title: string | null = named.value;
	return Result.ok(title);
}

function planInto(
	this t: Term,
	vt: Vt,
	ref frame: Frame,
): Result<void, TermError> {
	let planned = t.shown.planRows(vt, t.cursorInk, t.decor);
	if (!planned.ok) { return Result.err(frameFailure(planned.error)); }
	const look = vt.cursorLook();
	if (!look.ok) { return Result.err(TermError.FrameLookFailed); }
	frame.cursor = planned.value.cursor;
	frame.rows = move planned.value.rows;
	frame.look = look.value;
	frame.colors = vt.painted.palette;
	return Result.ok(null);
}

export function pumpFrame(
	this t: Term,
	owned: Selection | null = null,
): Result<Frame, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(idleFrame(false, false)); }
	const more = try t.drain();
	const vt = s.vt;
	let frame = idleFrame(more, t.ended);
	frame.held = vt.holding();
	if (!frame.held) { try t.planInto(vt, frame); }
	frame.title = try changedTitle(vt);
	frame.scroll = try t.scrollChange(vt);
	frame.selection = try t.selectionChange(vt, owned);
	const events = vt.takeEvents();
	frame.bells = events.bells;
	frame.notifications = events.notifications;
	frame.shell = events.shell;
	frame.copied = vt.takeClipboard();
	frame.asked = vt.clipboardAsked();
	t.ended = false;
	return Result.ok(move frame);
}

function scrollChange(
	this t: Term,
	vt: Vt,
): Result<ScrollReport | null, TermError> {
	const now = try vt.scrollReport();
	if (t.sentScroll == now) { return Result.ok(null); }
	t.sentScroll = now;
	const changed: ScrollReport | null = now;
	return Result.ok(changed);
}

function selectionChange(
	this t: Term,
	vt: Vt,
	owned: Selection | null,
): Result<SelectionChange | null, TermError> {
	const now = try vt.selection();
	const mine = now !== null && owned !== null && owned.marked() == now;
	const ends = mine ? owned?.ends() : now?.range;
	if (t.sentSelection == now && t.sentEnds == ends) { return Result.ok(null); }
	t.sentSelection = now;
	t.sentEnds = ends;
	const changed: SelectionChange | null = { marked: now, ends: ends };
	return Result.ok(changed);
}

export function predictTyped(this t: Term, bytes: Readonly<Span<uint8>>): void {
	const s = t.session;
	if (s === null || bytes.length == 0) { return; }
	const at = s.vt.cursor();
	t.decor.ahead.aheadTyped(
		bytes,
		at.ok ? at.value : null,
		t.cols,
		s.vt.painted.alternate,
		t.now(),
	);
}

export function inkCursor(
	this t: Term,
	ink: CellInk | null,
): Result<FrameRows, TermError> {
	t.cursorInk = ink;
	const s = t.session;
	if (s === null) { return Result.ok(FrameRows.none()); }
	const relit = t.shown.relitRows(s.vt, ink, t.decor);
	if (!relit.ok) { return Result.err(frameFailure(relit.error)); }
	return Result.ok(relit.value);
}
