import { flush } from "../../../../../../neon/src/core/runtime";
import { accessor } from "../../../../../../neon/src/core/signal";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
import { neonEvent } from "../../../../../../neon/src/render/event";
import { render } from "../../../../../../neon/src/render/host";
import {
	DEFAULT_FONT,
	FontStyle,
	registerFace,
} from "../../../../../../void/src/void2d/font";
import { Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../../void/src/void2d/types";
import { HookPane, KeyAnswer, UNHANDLED } from "../../../../config/hookPane";
import { holding } from "../../../../controller/controls";
import { Io, open } from "../../../../controller/terminalIo";
import { Term } from "../../../../controller/term";
import { Sink, onFresh, onPty, onTerm } from "../../../../controller/terminalRig";
import { KeyEvent, KeyMod, modSet } from "../../../../keys/keys";
import { Replay } from "../../../../pty/replay";
import { Pty, PtyError } from "../../../../pty/transport";
import { CommandDone } from "../../../../vt/vt";
import { text } from "../../../frame";
import { litShape } from "../../content/cursorModel";
import {
	committed,
	droppedFiles,
	focusChanged,
	keyReleased,
	keyed,
} from "./paneEvents";
import { KeyHook, PaneModel, ShellHook, closePane } from "./paneModel";
import { refresh } from "./paneRefresh";
import {
	Calls,
	NO_HOOK,
	TEST_METRICS,
	Written,
	afterExit,
	lifted,
	noCalls,
	paneOf,
	paneWith,
	pressed,
	timingAt,
	writtenBy,
} from "./paneRig";
import { TerminalPane } from "./terminalPane";

const FAMILY = "Pane Events Test Mono";

function shapes(this panes: PaneModel[]): string {
	return panes.map((m: PaneModel): string =>
		m.cursor.litShape()?.toString() ?? "none").join(" ");
}

test "of the panes a window opens only the focused one fills its cursor, and the others are outlines before they ever had the focus" {
	assert onFresh("one", (a: Term, first: Sink): void => {
		assert onFresh("two", (b: Term, second: Sink): void => {
			const panes = [paneOf(a, noCalls()), paneOf(b, noCalls())];
			registerFace("assets/JetBrainsMonoNL-Regular.ttf", FAMILY, 400,
				FontStyle.Normal);
			for (const m of panes) {
				m.metrics = {
					...TEST_METRICS,
					fontFamily: accessor((): string => FAMILY),
				};
			}
			const vh = createVoidHostWith(
				Scene2D.create(rgba(0, 0, 0, 1)),
				DEFAULT_FONT,
			);
			const dispose = render(element(<View>
				<TerminalPane model={panes[0]} focused={false} />
				<TerminalPane model={panes[1]} focused={true} />
			</View>), vh.host, vh.root);
			flush();
			for (const m of panes) { m.refresh(); }
			assert panes.shapes() == "BlockHollow Block", panes.shapes();
			panes[0].grid?.focus();
			assert panes.shapes() == "Block BlockHollow", panes.shapes();
			dispose();
			for (const m of panes) { m.closePane(); }
		}).ok;
	}).ok;
}

test "a key event with a modifier bit outside KeyMod is dropped and reported once, and the shell keeps running" {
	assert onTerm("ready", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		const stray = pressed("KeyA");
		stray.mods = 4096;
		m.keyed(stray);
		m.keyed(stray);
		const refusal =
			"key: modifier mask 4096 is not a whole number below 1024";
		assert calls.noted == `${refusal}\n`;
		assert m.notice.text.endsWith(refusal);
		assert t.session !== null;
	}).ok;
}

test "a shell killed by a signal keeps the window and names the signal; a key closes it" {
	assert afterExit(137, 9, 1000, (m: PaneModel, calls: Calls): void => {
		assert calls.exits == "";
		assert m.notice.text ==
			"the shell was killed by signal 9, press any key to close";
		assert m.view.text(0) == "last output";
		m.keyed(pressed("ShiftLeft"));
		m.keyed(pressed("MetaRight"));
		assert calls.exits == "";
		m.keyed(pressed("KeyA"));
		assert calls.exits == "137 ";
	}).ok;
}

test "a shell that fails as it starts keeps its own notice and also closes on a key" {
	assert afterExit(127, 0, 0, (m: PaneModel, calls: Calls): void => {
		assert m.notice.text.startsWith("the shell exited with code 127 " +
			"as it started: check command in config.ms");
		assert m.notice.text.endsWith("press any key to close");
		assert calls.exits == "";
		m.keyed(pressed("Enter"));
		assert calls.exits == "127 ";
	}).ok;
}

test "a dead shell takes no typed text, key release or focus change, and keeps its notice" {
	assert afterExit(137, 9, 1000, (m: PaneModel, calls: Calls, io: Io): void => {
		const text = m.notice.text;
		m.focusChanged(false);
		m.keyReleased(lifted("KeyA"));
		assert m.notice.text == text;
		assert io.controls.holding();
		assert calls.fatal == "";
		assert calls.noted == "";
	}).ok;
}

test "a key the program has no room for is a notice that says the input was dropped" {
	const pty: Pty = {
		...Replay.ofText("ready").toPty(),
		write: (data: Readonly<Span<uint8>>): Result<void, PtyError> => {
			return Result.err(PtyError.Backlogged);
		},
		exitCode: (): int32 | null => { return null; },
	};
	assert onPty(pty, (): float64 => 0, 80, 24, (t: Term): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		m.keyed(pressed("Enter"));
		m.refresh();
		assert calls.fatal == "";
		assert m.notice.text == "the program has not read the last 16 MB " +
			"sent to it, so this input was dropped";
	}).ok;
}

test "a key the config's onKey handles sends its text instead, and the keys it leaves pass through" {
	const w: Written = { sent: [] };
	const hook: KeyHook = {
		answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> => {
			return Result.ok(
				k.key == "KeyK" ? { handled: true, send: "hooked" } : UNHANDLED,
			);
		},
	};
	assert onPty(writtenBy(w), (): float64 => 0, 80, 24, (t: Term): void => {
		const m = paneWith(Io.open(t), noCalls(), timingAt(0), hook);
		m.refresh();
		m.keyed(pressed("KeyK"));
		m.keyed(pressed("Enter"));
		m.refresh();
		assert w.sent.join("|") == "hooked|\r", w.sent.join("|");
	}).ok;
}

test "Escape and Ctrl+C tell the window the person may be stopping the program, and still reach it" {
	const w: Written = { sent: [] };
	assert onPty(writtenBy(w), (): float64 => 0, 80, 24, (t: Term): void => {
		const calls = noCalls();
		const m = paneWith(Io.open(t), calls, timingAt(0), NO_HOOK);
		m.refresh();
		m.keyed(pressed("Enter"));
		const c = pressed("KeyC");
		c.unshifted = 99;
		m.keyed(c);
		assert calls.stops == 0;
		m.keyed(pressed("Escape"));
		assert calls.stops == 1;
		const ctrlC = pressed("KeyC");
		ctrlC.unshifted = 99;
		ctrlC.mods = modSet(KeyMod.Ctrl) as uint16;
		m.keyed(ctrlC);
		m.refresh();
		assert calls.stops == 2;
		assert w.sent.join("|").endsWith("\x1b|\x03"), w.sent.join("|");
	}).ok;
}

test "a key the input method took reaches the program once, as the method's text" {
	const w: Written = { sent: [] };
	const pty = writtenBy(w, "\x1b[>8u");
	assert onPty(pty, (): float64 => 0, 80, 24, (t: Term): void => {
		const m = paneWith(Io.open(t), noCalls(), timingAt(0), NO_HOOK);
		m.refresh();
		const press = pressed("KeyA");
		press.imeHandled = true;
		press.unshifted = 97;
		m.keyed(press);
		const typed = neonEvent("textinput");
		typed.text = "a";
		m.committed(typed);
		const release = lifted("KeyA");
		release.imeHandled = true;
		release.unshifted = 97;
		m.keyReleased(release);
		m.refresh();
		assert w.sent.join("|") == "a", w.sent.join("|");
	}).ok;
}

test "an onKey that fails is a notice, and the key still reaches the program" {
	const w: Written = { sent: [] };
	const hook: KeyHook = {
		answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> =>
			Result.err("onKey in config.ms failed: boom"),
	};
	assert onPty(writtenBy(w), (): float64 => 0, 80, 24, (t: Term): void => {
		const m = paneWith(Io.open(t), noCalls(), timingAt(0), hook);
		m.refresh();
		m.keyed(pressed("Enter"));
		m.refresh();
		assert m.notice.text == "onKey in config.ms failed: boom";
		assert w.sent.join("|") == "\r", w.sent.join("|");
	}).ok;
}

test "a hook's send writes to its pane's shell and its notify reaches the desktop" {
	const w: Written = { sent: [] };
	const keyHook: KeyHook = {
		answer: (pane: HookPane, k: KeyEvent): Result<KeyAnswer, string> => {
			pane.send("from onKey");
			return Result.ok(UNHANDLED);
		},
	};
	const shellHook: ShellHook = {
		prompted: (pane: HookPane, at: int32): Result<void, string> =>
			Result.ok(null),
		commandDone: (pane: HookPane, done: CommandDone): Result<void, string> => {
			pane.send(`exit ${done.exitCode ?? -1}`);
			pane.notify("done", `exit ${done.exitCode ?? -1}`);
			return Result.ok(null);
		},
	};
	const pty = writtenBy(w, "\x1b]133;C\x07\x1b]133;D;3\x07");
	assert onPty(pty, (): float64 => 0, 80, 24, (t: Term): void => {
		const calls = noCalls();
		const m = paneWith(Io.open(t), calls, timingAt(0), keyHook, shellHook);
		m.refresh();
		m.keyed(pressed("Enter"));
		assert w.sent.join("|") == "exit 3|from onKey|\r", w.sent.join("|");
		assert calls.notified == "done|exit 3\n", calls.notified;
	}).ok;
}

test "files dropped on a pane are typed into its terminal as their quoted paths, and an empty drop types nothing" {
	assert onTerm("ready", (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		m.droppedFiles(neonEvent("drop"));
		assert sink.sent == "", sink.sent;
		const e = neonEvent("drop");
		e.files = ["/tmp/a.txt", "/tmp/My File.png"];
		m.droppedFiles(e);
		when (windows) {
			assert sink.sent == "/tmp/a.txt \"/tmp/My File.png\"", sink.sent;
		} else {
			assert sink.sent == "/tmp/a.txt '/tmp/My File.png'", sink.sent;
		}
	}).ok;
}
