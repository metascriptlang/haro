import { KeyEvent } from "../keys/keys";
import { Reply, droppedPaths, replyTo, replyToRead, warningFor, Warning } from "../input/paste";
import { clear, copyText } from "../input/pointer";
import { answerClipboard, modes } from "../vt/vt";
import { Term, TermError, vtFailed, vtOf } from "./term";
import { PasteCheck } from "./termInput";
import { ClipRead, Controls, askRead, typed } from "./controls";

export enum Pasted {
	Sent,
	Empty,
	Held,
}

export function normalized(text: string, bracketed: boolean): string {
	const lf = text.split("\r\n").join("\n").split("\r").join("\n");
	return bracketed ? lf : lf.trimEnd();
}

function send(
	this c: Controls,
	t: Term,
	text: string,
	check: PasteCheck,
): Result<boolean, TermError> {
	try t.sendPaste(text, check);
	return c.typed(t);
}

export function paste(this c: Controls, t: Term, text: string): Result<Pasted, TermError> {
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(Pasted.Empty); }
	const terminalModes = try vt.modes();
	const bracketed = terminalModes.bracketedPaste;
	const clean = normalized(text, bracketed);
	if (clean == "" && !bracketed) { return Result.ok(Pasted.Empty); }
	const warning = warningFor(clean, bracketed);
	if (warning != Warning.None) {
		c.held = { text: clean, warning: warning };
		return Result.ok(Pasted.Held);
	}
	try c.send(t, clean, PasteCheck.Checked);
	return Result.ok(Pasted.Sent);
}

function answerRead(
	this c: Controls,
	t: Term,
	text: string,
	allow: boolean,
): Result<boolean, TermError> {
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	try vt.answerClipboard(text, allow);
	try t.sendReplies();
	return Result.ok(true);
}

export function clipboardAsked(this c: Controls): void {
	c.askRead(ClipRead.Answer);
}

export function clipboardText(this c: Controls, t: Term, text: string): Result<boolean, TermError> {
	if (c.waiting.length == 0) { return Result.err(TermError.ClipboardUnasked); }
	match (c.waiting.shift()) {
		ClipRead.Paste => {
			try c.paste(t, text);
			return Result.ok(true);
		},
		ClipRead.Answer => {
			if (text == "") { return c.answerRead(t, "", true); }
			c.reading = text;
			return Result.ok(true);
		},
	}
}

export function confirm(this c: Controls, t: Term): Result<boolean, TermError> {
	const held = c.held;
	if (held !== null) {
		c.held = null;
		try c.send(t, held.text, PasteCheck.Confirmed);
		return Result.ok(true);
	}
	const reading = c.reading;
	if (reading === null) { return Result.ok(false); }
	c.reading = null;
	return c.answerRead(t, reading, true);
}

export function cancel(this c: Controls, t: Term): Result<boolean, TermError> {
	if (c.held !== null) {
		c.held = null;
		return Result.ok(true);
	}
	if (c.reading === null) { return Result.ok(false); }
	c.reading = null;
	return c.answerRead(t, "", false);
}

export function answerHeld(this c: Controls, t: Term, e: KeyEvent): Result<boolean, TermError> {
	const mods = e.mods;
	const reply = c.held !== null ? replyTo(e.key, mods) : replyToRead(e.key, mods);
	match (reply) {
		Reply.Confirm => { try c.confirm(t); },
		Reply.Cancel => { try c.cancel(t); },
		Reply.Ignore => {},
	}
	return Result.ok(true);
}

export function drop(this c: Controls, t: Term, paths: string[]): Result<boolean, TermError> {
	try c.paste(t, droppedPaths(paths));
	return Result.ok(true);
}

export function pasteFrom(this c: Controls): void {
	c.askRead(ClipRead.Paste);
}

export function copyKept(this c: Controls, t: Term): Result<boolean, TermError> {
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	const got = try c.pointer.copyText(vt);
	if (got === null) { return Result.ok(false); }
	c.asks.copy = got;
	return Result.ok(true);
}

export function copySelection(this c: Controls, t: Term): Result<boolean, TermError> {
	const copied = try c.copyKept(t);
	if (!copied) { return Result.ok(false); }
	const vt = t.vtOf();
	if (vt !== null) { try c.pointer.clear(vt); }
	return Result.ok(true);
}
