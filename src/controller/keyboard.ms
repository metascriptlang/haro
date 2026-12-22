import { KeyEvent, KeyMod } from "../keys/keys";
import { Action, Keybind } from "../input/bindings";
import { bindFor, resolve } from "../input/keymap";
import { AppCommandKind, commandOf } from "../command/command";
import { clear } from "../input/pointer";
import { ROWS_PER_NOTCH } from "../input/wheel";
import {
	PromptJump,
	alternateScreen,
	jumpToPrompt,
	scrollBottom,
	scrollLines,
	scrollPages,
	scrollTop,
} from "../vt/vt";
import { Term, TermError, vtFailed, vtOf } from "./term";
import { clearScreen, cooked } from "./termInput";
import { Controls, holding, typed } from "./controls";
import { selectAll } from "./selectBy";
import { answerHeld, copySelection, pasteFrom } from "./clipboard";

const SUPER_ONLY: BitSet<KeyMod> = (0 as BitSet<KeyMod>).incl(KeyMod.Super);
const KEYBOARD_ROWS: int32 = ROWS_PER_NOTCH as int32;

function runKeybind(
	this c: Controls,
	t: Term,
	bind: Keybind | null,
): Result<boolean, TermError> {
	if (bind === null) { return Result.ok(false); }
	return c.act(t, bind.action, bind.text);
}

export function act(
	this c: Controls,
	t: Term,
	action: Action,
	text: string = "",
): Result<boolean, TermError> {
	if (action == Action.CloseWindow) {
		c.asks.actions.push(action);
		return Result.ok(true);
	}
	if (action == Action.ViewCommand) {
		c.asks.views.push(text);
		return Result.ok(true);
	}
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	const command = commandOf(action);
	if (command !== null) {
		if (command.kind == AppCommandKind.FocusDirection && !c.openSides.has(command.direction)) {
			return Result.ok(false);
		}
		c.asks.actions.push(action);
		return Result.ok(true);
	}
	match (action) {
		Action.SendText => {
			try t.sendText(text);
			try c.typed(t);
		},
		Action.Copy => { return c.copySelection(t); },
		Action.Paste => { c.pasteFrom(); },
		Action.SelectAll => { try c.selectAll(vt); },
		Action.ClearScrollback => {
			if (!(try t.clearScreen())) { return Result.ok(false); }
			try c.pointer.clear(vt);
		},
		Action.PageUp => { try vt.scrollPages(-1); },
		Action.PageDown => { try vt.scrollPages(1); },
		Action.PromptUp => { try vt.jumpToPrompt(PromptJump.Previous); },
		Action.PromptDown => { try vt.jumpToPrompt(PromptJump.Next); },
		Action.LineUp => { vt.scrollLines(-KEYBOARD_ROWS); },
		Action.LineDown => { vt.scrollLines(KEYBOARD_ROWS); },
		Action.Top => { vt.scrollTop(); },
		Action.Bottom => { vt.scrollBottom(); },
		_ => { throw new Error(`no keyboard action for ${action.toString()}`); },
	}
	return Result.ok(true);
}

export function closeKey(this c: Controls, t: Term): Result<boolean, TermError> {
	const vt = t.vtOf();
	if (vt !== null) {
		const alt = try vt.alternateScreen();
		const bind = bindFor(c.keybinds, "KeyW", SUPER_ONLY, alt);
		if (try c.runKeybind(t, bind)) { return Result.ok(true); }
	}
	c.asks.actions.push(Action.ClosePane);
	return Result.ok(true);
}

export function closeWindow(this c: Controls): void {
	c.asks.close = true;
}

export function keyDown(
	this c: Controls,
	t: Term,
	e: KeyEvent,
): Result<boolean, TermError> {
	const handled = try c.controlKey(t, e);
	c.consumedKey = handled ? e.key : "";
	return Result.ok(handled);
}

export function keyUp(this c: Controls, e: KeyEvent): boolean {
	return c.holding() || e.key == c.consumedKey;
}

function controlKey(
	this c: Controls,
	t: Term,
	e: KeyEvent,
): Result<boolean, TermError> {
	if (c.holding()) { return c.answerHeld(t, e); }
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	const alt = try vt.alternateScreen();
	const mods = e.cooked().mods;
	if (try c.runKeybind(t, bindFor(c.keybinds, e.key, mods, alt))) {
		return Result.ok(true);
	}
	const action = resolve(e.key, mods, alt);
	if (action === null) { return Result.ok(false); }
	return c.act(t, action);
}
