import {
	KeyAction,
	KeyEvent,
	NO_MODS,
	heldAfter,
	keyEvent,
	releasesOf,
	withoutAltGr,
} from "../keys/keys";
import { Session, SessionError } from "../session/session";
import {
	MouseAction,
	MouseGeometry,
	MouseInput,
	PasteError,
	alternateScreen,
	cursor,
	scrollBottom,
	writeText,
} from "../vt/vt";
import { holdsButton } from "./mouseButton";
import { Term, TermError, vtFailed } from "./term";

export enum PasteCheck {
	Checked,
	Confirmed,
}

function writeFailure(error: SessionError): TermError {
	return error == SessionError.PtyBacklogged
		? TermError.InputBacklogged
		: TermError.WriteFailed;
}

function sendBytes(
	this s: Session,
	bytes: Readonly<Span<uint8>>,
): Result<boolean, TermError> {
	if (bytes.length == 0) { return Result.ok(false); }
	const sent = s.send(bytes);
	if (!sent.ok) { return Result.err(writeFailure(sent.error)); }
	return Result.ok(true);
}

function sendBuffered(
	this t: Term,
	s: Session,
	n: int32,
): Result<boolean, TermError> {
	return sendBytes(s, t.buf[0..n]);
}

export function cooked(this key: KeyEvent): KeyEvent {
	when (windows) {
		return key.withoutAltGr().withNumLockApplied();
	} else {
		return key.withoutAltGr();
	}
}

function sendKeyEvent(
	this t: Term,
	s: Session,
	key: KeyEvent,
): Result<boolean, TermError> {
	const encoded = t.keys.encode(s.vt, key, t.buf);
	if (!encoded.ok) { return Result.err(TermError.EncodeFailed); }
	return t.sendBuffered(s, encoded.value);
}

export function sendKey(
	this t: Term,
	typed: KeyEvent,
): Result<boolean, TermError> {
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

export function sendInput(
	this t: Term,
	bytes: Readonly<Span<uint8>>,
): Result<boolean, TermError> {
	const s = t.session;
	if (s === null) { return Result.ok(false); }
	return s.sendBytes(bytes);
}

export function sendText(
	this t: Term,
	text: string,
): Result<boolean, TermError> {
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

export function sendFocus(
	this t: Term,
	gained: boolean,
): Result<void, TermError> {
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
