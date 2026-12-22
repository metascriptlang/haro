import { MouseButton } from "./mouseButton";
import { KeyEvent, KeyMod } from "../keys/keys";
import { selected } from "../input/pointer";
import { OPEN_MOD } from "../input/mouseRules";
import { View, fitRows, open, paint } from "../app/frame";
import { bounds } from "../select/select";
import { Term } from "./term";
import { releaseHeldKey, sendKey } from "./termInput";
import { pumpFrame } from "./termFrame";
import { Controls, Hit } from "./controls";
import { keyDown } from "./keyboard";
import {
	autoscrollTick,
	PressPlan,
	endDrag,
	planPress,
	pointerDown,
	pointerMove,
	pointerUp,
	roll,
	syncSelection,
} from "./mouse";
import { CLIPBOARD_MODS } from "../input/keymap";
import { KeyMod, NO_MODS, modSet } from "../keys/keys";
const CTRL = modSet(KeyMod.Ctrl);
const OPEN = modSet(OPEN_MOD);
when (macos) {
	const RECT = modSet(KeyMod.Alt);
} else {
	const RECT = modSet(KeyMod.Ctrl).incl(KeyMod.Alt);
}
const SHIFT = modSet(KeyMod.Shift);
import {
	Sink,
	spotAt,
	boardOf,
	settled,
	drag,
	handled,
	hitAt,
	hitWith,
	key,
	lines,
	offsetOf,
	onTerm,
} from "./terminalRig";

test "while a paste is held the wheel, the buttons and the pointer do nothing" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("a\nb");
		const bottom = offsetOf(t);
		assert handled(settled(clip, c, t, c.keyDown(t, key("KeyV", CLIPBOARD_MODS))));
		assert !handled(c.roll(t, 1, hitAt(0, 0)));
		assert offsetOf(t) == bottom;
		assert !handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(0, 0), 0)));
		assert !c.pointer.dragging;
		assert !handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Right, hitAt(0, 0), 0)));
		assert clip.reads == 1 && clip.copied == "";
	}).ok;
}

test "wheel arrows on the alternate screen tap each key and leave the held key to be released" {
	assert onTerm("\x1b[?1049h\x1b[>11u", (ctrl: Term, ctrlSink: Sink): void => {
		const c = Controls.open();
		assert ctrl.sendKey(key("ControlLeft", CTRL)).ok;
		ctrlSink.sent = "";
		assert c.roll(ctrl, 1, hitAt(0, 0)).ok;
		assert ctrlSink.sent == "\x1b[1;1:1A\x1b[1;1:3A\x1b[1;1:1A\x1b[1;1:3A\x1b[1;1:1A\x1b[1;1:3A";
		ctrlSink.sent = "";
		assert ctrl.releaseHeldKey().ok;
		assert ctrlSink.sent == "\x1b[57442;5:3u\x1b[57448;1:3u";
	}).ok;
	assert onTerm("\x1b[?1049h\x1b[>3u", (letter: Term, letterSink: Sink): void => {
		const c = Controls.open();
		const a: KeyEvent = { ...key("KeyA", NO_MODS), text: "a", unshifted: 0x61 };
		assert letter.sendKey(a).ok;
		assert c.roll(letter, -1, hitAt(0, 0)).ok;
		letterSink.sent = "";
		assert letter.releaseHeldKey().ok;
		assert letterSink.sent == "\x1b[97;1:3u";
	}).ok;
}

test "the wheel scrolls three rows a notch on the primary screen and accumulates fractions" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const bottom = offsetOf(t);
		assert handled(c.roll(t, 1, hitAt(0, 0)));
		assert offsetOf(t) == bottom - 3;
		assert handled(c.roll(t, 2, hitAt(0, 0)));
		assert offsetOf(t) == bottom - 9;
		assert handled(c.roll(t, -1, hitAt(0, 0)));
		assert offsetOf(t) == bottom - 6;
		assert !handled(c.roll(t, 0.25, hitAt(0, 0)));
		assert handled(c.roll(t, 0.25, hitAt(0, 0)));
		assert offsetOf(t) == bottom - 7;
		assert sink.sent == "";
	}).ok;
}

test "on the alternate screen the wheel is arrow keys, in the cursor key mode the program set" {
	assert onTerm("\x1b[?1049h", (a: Term, normal: Sink): void => {
		const c = Controls.open();
		assert !handled(c.roll(a, 1, hitAt(0, 0)));
		assert normal.sent == "\x1b[A\x1b[A\x1b[A";
		assert !handled(c.roll(a, -1, hitAt(0, 0)));
		assert normal.sent == "\x1b[A\x1b[A\x1b[A\x1b[B\x1b[B\x1b[B";
	}).ok;
	assert onTerm("\x1b[?1049h\x1b[?1h", (b: Term, app: Sink): void => {
		const c = Controls.open();
		assert !handled(c.roll(b, 1, hitAt(0, 0)));
		assert app.sent == "\x1bOA\x1bOA\x1bOA";
	}).ok;
	assert onTerm("\x1b[?1049h\x1b[?1007l", (d: Term, off: Sink): void => {
		const c = Controls.open();
		assert c.roll(d, 1, hitAt(0, 0)).ok;
		assert off.sent == "";
	}).ok;
}

test "an app that tracks the mouse gets presses, releases and wheel notches as its own reports" {
	assert onTerm(lines(30) + "\x1b[?1000h\x1b[?1006h", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("x");
		const bottom = offsetOf(t);
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(2, 1), 0)));
		assert !c.pointer.dragging;
		assert sink.sent == "\x1b[<0;3;2M";
		assert handled(c.pointerUp(t, MouseButton.Left, hitAt(2, 1)));
		assert sink.sent == "\x1b[<0;3;2M\x1b[<0;3;2m";
		assert !handled(c.roll(t, 1, hitAt(0, 0)));
		assert offsetOf(t) == bottom;
		assert sink.sent == "\x1b[<0;3;2M\x1b[<0;3;2m\x1b[<64;1;1M\x1b[<64;1;1M\x1b[<64;1;1M";
		assert !handled(c.pointerUp(t, MouseButton.Left, hitAt(0, 0)));
	}).ok;
}

test "motion is reported only in the modes that ask for it, and the held button rides along" {
	assert onTerm("\x1b[?1002h\x1b[?1006h", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("x");
		assert !handled(c.pointerMove(t, hitAt(1, 1), false));
		assert sink.sent == "";
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(1, 1), 0)));
		assert !handled(c.pointerMove(t, hitAt(4, 1), true));
		assert sink.sent == "\x1b[<0;2;2M\x1b[<32;5;2M";
	}).ok;
}

test "shift hands the mouse back from an app that tracks it, and a wheel reported to the app drops the selection" {
	assert onTerm(lines(30) + "\x1b[?1000h\x1b[?1006h", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("x");
		const bottom = offsetOf(t);
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(0, 1, SHIFT), 0)));
		assert c.pointer.dragging;
		assert handled(c.pointerMove(t, hitWith(5, 1, SHIFT), true));
		assert c.pointer.selected();
		assert sink.sent == "";
		assert handled(c.roll(t, 1, hitWith(0, 0, SHIFT)));
		assert offsetOf(t) == bottom - 3;
		assert c.pointer.selected();
		assert handled(c.roll(t, 1, hitAt(0, 0)));
		assert !c.pointer.selected();
		assert sink.sent == "\x1b[<64;1;1M\x1b[<64;1;1M\x1b[<64;1;1M";
	}).ok;
}

test "an open-modifier click hands over the link under it, a link to a program too, and on text or without the modifier nothing" {
	const text = "\x1b]8;;https://example.com/a\x07link\x1b]8;;\x07 " +
		"\x1b]8;;file:///c:/x.exe\x07bad\x1b]8;;\x07 plain";
	assert onTerm(text, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("");
		const clip = board;
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(1, 0, OPEN), 0)));
		assert board.opened == "https://example.com/a";
		board.opened = "";
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(6, 0, OPEN), 0)));
		assert board.opened == "file:///c:/x.exe";
		board.opened = "";
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(12, 0, OPEN), 10000)));
		assert board.opened == "";
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(1, 0, NO_MODS), 20000)));
		assert board.opened == "";
	}, 30, 5).ok;
}

test "an open-modifier click on a URL written as plain text opens it, wrapped over rows too" {
	const text = "see https://example.com/p. ok\r\n\r\nhttps://example.com/long/wrapped/path";
	assert onTerm(text, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("");
		const clip = board;
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(8, 0, OPEN), 0)));
		assert board.opened == "https://example.com/p";
		board.opened = "";
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(1, 0, OPEN), 10000)).ok;
		assert board.opened == "";
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(2, 3, OPEN), 20000)));
		assert board.opened == "https://example.com/long/wrapped/path";
		board.opened = "";
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(8, 0, NO_MODS), 30000)).ok;
		assert board.opened == "";
	}, 30, 5).ok;
}

function hoverText(this c: Controls): string {
	const link = c.pointer.hover;
	if (link === null) { return "none"; }
	const s = link.stretches[0];
	return `${link.uri} ${s.row}:${s.from}-${s.to}`;
}

test "with the open modifier held, moving over a link or a plain URL sets the hover and off it clears it" {
	const text = "\x1b]8;;https://example.com/a\x07link\x1b]8;;\x07 see https://b.io. ok";
	assert onTerm(text, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert c.hoverText() == "none";
		assert handled(c.pointerMove(t, hitWith(1, 0, OPEN), false));
		assert c.hoverText() == "https://example.com/a 0:0-4";
		assert !handled(c.pointerMove(t, hitWith(2, 0, OPEN), false));
		assert handled(c.pointerMove(t, hitWith(12, 0, OPEN), false));
		assert c.hoverText() == "https://b.io 0:9-21";
		assert handled(c.pointerMove(t, hitWith(30, 0, OPEN), false));
		assert c.hoverText() == "none";
		assert handled(c.pointerMove(t, hitWith(1, 0, OPEN), false));
		assert handled(c.pointerMove(t, hitWith(1, 0, NO_MODS), false));
		assert c.hoverText() == "none";
	}, 40, 5).ok;
}

test "a press clears the hover, and an app that tracks the mouse never gets one" {
	const text = "https://b.io";
	assert onTerm(text, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("");
		assert handled(c.pointerMove(t, hitWith(1, 0, OPEN), false));
		assert c.hoverText() != "none";
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(1, 0, NO_MODS), 0)).ok;
		assert c.hoverText() == "none";
	}, 40, 5).ok;
	assert onTerm("\x1b[?1000h\x1b[?1006h" + text, (t: Term, sink: Sink): void => {
		const c = Controls.open();
		assert !handled(c.pointerMove(t, hitWith(1, 0, OPEN), false));
		assert c.hoverText() == "none";
	}, 40, 5).ok;
}

test "dragging with the rectangle modifiers selects a block, and the same drag without them a run of text" {
	assert onTerm("abcdef\r\nghijkl\r\nmnopqr", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("");
		const clip = board;
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(1, 0, RECT), 0)));
		assert handled(c.pointerMove(t, hitWith(3, 1, RECT), true));
		assert c.pointerUp(t, MouseButton.Left, hitAt(3, 1)).ok;
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Right, hitAt(0, 0), 1000)));
		assert board.copied == "bcd\nhij";
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(1, 0), 2000)));
		assert handled(c.pointerMove(t, hitAt(3, 1), true));
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Right, hitAt(0, 0), 3000)));
		assert board.copied == "bcdef\nghij";
	}, 20, 5).ok;
}

test "a shift press extends the selection from its anchor, unless it lands inside the repeat interval" {
	assert onTerm("alpha beta", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("");
		const clip = board;
		assert drag(c, t, clip, spotAt(0, 0), spotAt(4, 0));
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(7, 0, SHIFT), 5000)));
		assert c.pointer.dragging;
		assert handled(c.pointerMove(t, hitWith(8, 0, SHIFT), true));
		assert c.pointerUp(t, MouseButton.Left, hitAt(8, 0)).ok;
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Right, hitAt(0, 0), 6000)));
		assert board.copied == "alpha bet";
		assert drag(c, t, clip, spotAt(0, 0), spotAt(4, 0));
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitWith(7, 0, SHIFT), 100)));
		assert !c.pointer.selected();
	}, 20, 5).ok;
}

test "a finished drag copies its selection only when copy on select is on, and keeps it selected" {
	assert onTerm("alpha beta", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("");
		const clip = board;
		assert drag(c, t, clip, spotAt(0, 0), spotAt(4, 0));
		assert board.copied == "";
		c.pointer.copyOnSelect = true;
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(6, 0), 1000)).ok;
		assert c.pointerMove(t, hitAt(9, 0), true).ok;
		assert handled(settled(clip, c, t, c.pointerUp(t, MouseButton.Left, hitAt(9, 0))));
		assert board.copied == "beta";
		assert c.pointer.selected();
		board.copied = "";
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(2, 0), 5000)).ok;
		assert !handled(settled(clip, c, t, c.pointerUp(t, MouseButton.Left, hitAt(2, 0))));
		assert board.copied == "";
	}, 20, 5).ok;
}

test "the middle button does nothing here: it neither pastes nor disturbs a selection" {
	assert onTerm("alpha beta", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("pasted");
		const clip = board;
		assert drag(c, t, clip, spotAt(0, 0), spotAt(4, 0));
		assert !handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Middle, hitAt(7, 0), 2000)));
		assert board.reads == 0 && sink.sent == "";
		assert c.pointer.selected();
	}).ok;
}

test "a right click copies a selection and otherwise pastes" {
	assert onTerm("alpha beta", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const board = boardOf("pasted");
		const clip = board;
		assert !handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Right, hitAt(0, 0), 0)));
		assert sink.sent == "pasted";
		assert drag(c, t, clip, spotAt(0, 0), spotAt(4, 0));
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Right, hitAt(0, 0), 1000)));
		assert board.copied == "alpha";
		assert sink.sent == "pasted";
		assert !c.pointer.selected();
	}).ok;
}

test "a move that finds the button released ends the drag, and a wheel while dragging extends it" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("");
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(0, 4), 0)).ok;
		assert handled(c.pointerMove(t, hitAt(3, 4), true));
		assert handled(c.roll(t, 1, hitAt(0, 0)));
		const kept = c.pointer.sel;
		assert kept !== null;
		if (kept !== null) { assert kept.bounds().start.row < kept.bounds().end.row; }
		assert !handled(c.pointerMove(t, hitAt(5, 4), false));
		assert !c.pointer.dragging;
	}).ok;
}

test "a drag selects cells that the next frame draws with their colours swapped" {
	assert onTerm("alpha beta\r\ngamma", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("");
		assert drag(c, t, clip, spotAt(2, 0), spotAt(3, 1));
		const view = View.open();
		view.fitRows(t.shown.length as int32);
		const frame = t.pumpFrame();
		assert frame.ok;
		if (frame.ok) {
			const rows = frame.value.rows;
			if (rows !== null) { view.paint(rows); }
		}
		const top = view.grid.at(0).line;
		assert top.runs.length == 2;
		assert top.runs[1].units == 18;
		assert top.runs[1].bg == top.runs[0].fg;
		const bottom = view.grid.at(1).line;
		assert bottom.runs[0].units == 4;
		assert bottom.runs[0].bg == bottom.runs[1].fg;
		const dropped = c.syncSelection(t.session!.vt);
		assert dropped.ok;
		if (dropped.ok) { assert !dropped.value; }
	}).ok;
}

test "a drag held past the top edge scrolls back a row per tick, and the release stops it" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("");
		const bottom = offsetOf(t);
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(3, 2), 0)).ok;
		const above: Hit = { ...hitAt(3, 0), y: -12 };
		assert c.pointerMove(t, above, true).ok;
		assert c.autoscroll == -1;
		assert handled(c.autoscrollTick(t));
		assert handled(c.autoscrollTick(t));
		assert offsetOf(t) == bottom - 2;
		const kept = c.pointer.sel;
		assert kept !== null;
		if (kept !== null) { assert kept.bounds().start.row == bottom - 2; }
		assert c.pointerUp(t, MouseButton.Left, above).ok;
		assert !handled(c.autoscrollTick(t));
		assert offsetOf(t) == bottom - 2;
	}).ok;
}

test "losing focus mid-drag ends the drag and its scrolling, and keeps the selection" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("");
		const bottom = offsetOf(t);
		assert settled(clip, c, t, c.pointerDown(t, MouseButton.Left, hitAt(3, 2), 0)).ok;
		const above: Hit = { ...hitAt(3, 0), y: -12 };
		assert c.pointerMove(t, above, true).ok;
		c.endDrag();
		assert !handled(c.autoscrollTick(t));
		assert offsetOf(t) == bottom;
		assert !c.pointer.dragging;
		assert c.pointer.selected();
	}).ok;
}

test "a press in the padding reaches a tracking app as the nearest cell" {
	assert onTerm("\x1b[?1000h\x1b[?1006h", (t: Term, sink: Sink): void => {
		const c = Controls.open();
		const clip = boardOf("");
		const base = hitAt(0, 0);
		const padded: Hit = {
			...base,
			x: -6,
			y: -6,
			cell: { ...base.cell, width: 180, height: 100, padLeft: 10, padTop: 10, padRight: 10, padBottom: 10 },
		};
		assert handled(settled(clip, c, t, c.pointerDown(t, MouseButton.Left, padded, 0)));
		assert sink.sent == "\x1b[<0;1;1M";
	}).ok;
}

test "a press picks one plan from the button, the modifiers, mouse tracking and a link under it" {
	const none = 0 as BitSet<KeyMod>;
	const ctrl = none.incl(KeyMod.Ctrl);
	const open = none.incl(OPEN_MOD);
	const shift = none.incl(KeyMod.Shift);
	assert planPress(MouseButton.Left, open, true, true) == PressPlan.Link;
	assert planPress(MouseButton.Left, ctrl, false, false) == PressPlan.Select;
	assert planPress(MouseButton.Right, ctrl, false, true) == PressPlan.CopyOrPaste;
	assert planPress(MouseButton.Left, none, true, true) == PressPlan.Report;
	assert planPress(MouseButton.Left, shift, true, false) == PressPlan.Select;
	assert planPress(MouseButton.Right, none, true, false) == PressPlan.Report;
	assert planPress(MouseButton.Right, shift, true, false) == PressPlan.CopyOrPaste;
	assert planPress(MouseButton.Middle, none, false, false) == PressPlan.Ignore;
}
