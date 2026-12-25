import {
	installClipboardServices,
} from "../../../../../../neon/src/api/clipboardServices";
import { commandOf } from "../../../../command/command";
import { defaults } from "../../../../config/config";
import { HookPane } from "../../../../config/hookPane";
import { Io, open, port } from "../../../../controller/terminalIo";
import { MouseButton } from "../../../../controller/mouseButton";
import { Term } from "../../../../controller/term";
import {
	Sink,
	hitAt,
	hitWith,
	lines,
	onFresh,
	onTerm,
} from "../../../../controller/terminalRig";
import { RowNote, RowTint } from "../../../../grid/lines";
import { Action, actionNamed, actionNames } from "../../../../input/bindings";
import { OPEN_MOD } from "../../../../input/mouseRules";
import { NO_MODS, modSet } from "../../../../keys/keys";
import { Marked } from "../../../../select/select";
import {
	CommandDone,
	CursorShape,
	ScrollReport,
	scrollLines,
	selectionSet,
	writeText,
} from "../../../../vt/vt";
import { View, fitRows, open, text } from "../../../frame";
import { Stats, empty } from "../../../stats";
import { showCursor } from "../../content/cursor";
import { NoticeModel, open } from "../notice/noticeModel";
import { PasteDialogModel, open } from "../paste/pasteDialogModel";
import { fitGrid } from "./paneLayout";
import { PaneModel, ShellHook, closePane, open } from "./paneModel";
import { hosted, refresh } from "./paneRefresh";
import {
	Board,
	Calls,
	NO_HOOK,
	NO_SHELL_HOOK,
	Scheduled,
	TEST_METRICS,
	Written,
	afterExit,
	closeAsked,
	desktopFor,
	noCalls,
	paneOf,
	paneWith,
	reportFor,
	timingAt,
	timingCounting,
	withClipboard,
} from "./paneRig";

test "an applied frame is stamped by the host's clock into the stats the pane was given" {
	assert onFresh("abc", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const stats = Stats.empty();
		stats.recording = true;
		stats.noteKey(10);
		const view = View.open();
		view.fitRows(t.shown.length as int32);
		const m = PaneModel.open(
			Io.open(t).port(),
			view,
			desktopFor(calls),
			reportFor(calls),
			timingAt(15.5),
			NO_HOOK,
			NO_SHELL_HOOK,
			TEST_METRICS,
			defaults(),
			NoticeModel.open(),
			PasteDialogModel.open(),
			stats,
		);
		m.refresh();
		assert stats.line().includes("echo n=1 p50=5.5 max=5.5");
	}).ok;
}

test "a program's title reaches the window" {
	assert onFresh("\x1b]2;vim\x07", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		assert calls.title == "vim";
	}).ok;
}

test "a bell in a pane that never had the focus asks for attention once per frame and marks the title until the focus comes to it" {
	assert onFresh("\x07\x07\x1b]2;vim\x07", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		assert calls.attentions == 1, `${calls.attentions}`;
		assert calls.title == "vim";
		assert calls.titleBelled;
		m.refresh();
		assert calls.attentions == 1, `${calls.attentions}`;
		assert calls.titleBelled;
		m.cursor.focused = true;
		m.refresh();
		assert !calls.titleBelled;
		assert calls.title == "vim";
	}).ok;
}

test "a bell while the window is focused neither asks for attention nor marks the title" {
	assert onFresh("\x07", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.cursor.focused = true;
		m.refresh();
		assert calls.attentions == 0;
		assert !calls.titleBelled;
		assert calls.title == "";
	}).ok;
}

test "a program's notification reaches the host only while the window is unfocused" {
	assert onFresh("\x1b]9;saved\x07", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.cursor.focused = true;
		m.refresh();
		assert calls.notified == "";
		const s = t.session;
		assert s !== null;
		if (s !== null) { s.vt.writeText("\x1b]777;notify;make;done\x07"); }
		m.cursor.focused = false;
		m.refresh();
		assert calls.notified == "make|done\n";
	}).ok;
}

test "a close reaches the window as close pane with no pane dialog, a program running or not" {
	assert onTerm("$ ", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		sink.busy = true;
		assert !m.closeAsked();
		assert calls.actions == "ClosePane ";
		sink.busy = false;
		assert !m.closeAsked();
		assert calls.actions == "ClosePane ClosePane ";
		assert calls.closed == 0;
	}).ok;
}

test "a shell that exits with a status, a failed last command's or a signal-like one, closes at once" {
	assert afterExit(1, 0, 1000, (m: PaneModel, calls: Calls): void => {
		assert calls.exits == "1 ";
		assert m.notice.text == "";
	}).ok;
	assert afterExit(130, 0, 1000, (m: PaneModel, calls: Calls): void => {
		assert calls.exits == "130 ";
	}).ok;
}

test "a shell that exits with zero closes the window at once" {
	assert afterExit(0, 0, 1000, (m: PaneModel, calls: Calls): void => {
		assert calls.exits == "0 ";
		assert m.notice.text == "";
	}).ok;
}

test "the close pane command closes a dead shell's pane at once, with no confirmation" {
	assert afterExit(137, 9, 1000, (m: PaneModel, calls: Calls): void => {
		assert !m.closeAsked();
		assert calls.actions == "ClosePane ";
	}).ok;
}

test "refreshes are counted, and a frame that has more output waiting is followed by a scheduled refresh" {
	assert onFresh(lines(120000), (t: Term, sink: Sink): void => {
		const scheduled: Scheduled = { runs: [] };
		const m = paneWith(Io.open(t), noCalls(), timingCounting(scheduled));
		m.refresh();
		assert m.stats.line().startsWith("refreshes=1 more=1 held=0");
		assert scheduled.runs.length == 1;
		scheduled.runs[0]();
		assert m.stats.tally.refreshes == 2;
	}).ok;
}

test "a frame held by synchronized output is counted each time, and its recheck timer is not doubled" {
	assert onFresh("abc\x1b[?2026h", (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		m.refresh();
		assert m.stats.line().startsWith("refreshes=1 more=0 held=1");
		const timer = m.holdTimer;
		assert timer !== null;
		m.refresh();
		assert m.stats.tally.held == 2;
		assert m.holdTimer == timer;
		clearTimeout(timer);
	}).ok;
}

test "dragging above the grid keeps a refresh timer running for the autoscroll, one at a time" {
	assert onTerm(lines(30), (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		assert m.scrollTimer === null;
		m.io.press(MouseButton.Left, hitAt(3, 2), 0);
		m.io.move({ ...hitAt(3, 0), y: -12 }, true);
		m.refresh();
		assert m.autoscrolling;
		const timer = m.scrollTimer;
		assert timer !== null;
		m.refresh();
		assert m.scrollTimer == timer;
		clearTimeout(timer);
	}).ok;
}

test "a program's clipboard write reaches the system clipboard" {
	assert onFresh("\x1b]52;c;aGk=\x07", (t: Term, sink: Sink): void => {
		const board: Board = { copied: [], offer: "", reads: 0 };
		withClipboard(board, (): void => {
			paneOf(t, noCalls()).refresh();
		});
		assert board.copied.length == 1;
		assert board.copied[0] == "hi";
	}).ok;
}

test "a clipboard write the OS refuses is told to the user" {
	assert onFresh("\x1b]52;c;aGk=\x07", (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		installClipboardServices({
			getClipboard: async (): Promise<string> => "",
			setClipboard: (text: string): void => { throw new Error("refused"); },
		});
		m.refresh();
		installClipboardServices(null);
		assert m.notice.text.startsWith("Haro could not copy to the clipboard");
	}).ok;
}

test "a clipboard read the program asks for goes to the system clipboard, once per ask" {
	assert onFresh("\x1b]52;c;?\x07", (t: Term, sink: Sink): void => {
		const board: Board = { copied: [], offer: "x", reads: 0 };
		withClipboard(board, (): void => {
			const m = paneOf(t, noCalls());
			m.refresh();
			m.refresh();
		});
		assert board.reads == 1;
	}).ok;
}

test "a clipboard read the OS refuses is told to the user" {
	const panes: PaneModel[] = [];
	installClipboardServices({
		getClipboard: async (): Promise<string> => { throw new Error("refused"); },
		setClipboard: (text: string): void => {},
	});
	assert onFresh("\x1b]52;c;?\x07", (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		panes.push(m);
		m.refresh();
	}).ok;
	for (let i = 0; i < 4; i++) { await Promise.resolve(0); }
	installClipboardServices(null);
	assert panes[0].notice.text.startsWith("Haro could not read the clipboard");
}

test "every named app command reaches the window through the pane" {
	assert onFresh("", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		let expected = "";
		for (const name of actionNames().split(", ")) {
			const action = actionNamed(name);
			if (action === null || commandOf(action) === null) { continue; }
			m.hosted(action);
			expected += `${action.toString()} `;
		}
		assert expected != "";
		assert calls.actions == expected, calls.actions;
		assert calls.fatal == "" && m.notice.text == "";
	}).ok;
}

test "font size, split, tab and sidebar actions go to the window" {
	assert onFresh("", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.hosted(Action.IncreaseFontSize);
		m.hosted(Action.ResetFontSize);
		m.hosted(Action.SplitRight);
		m.hosted(Action.GotoTab9);
		m.hosted(Action.ToggleSidebar);
		assert calls.actions ==
			"IncreaseFontSize ResetFontSize SplitRight GotoTab9 ToggleSidebar ";
		assert calls.fatal == "" && m.notice.text == "";
	}).ok;
}

test "the open and reload config actions reach the host, and an action the window does not run is reported" {
	assert onFresh("", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.hosted(Action.OpenConfig);
		m.hosted(Action.ReloadConfig);
		m.hosted(Action.ReloadConfig);
		assert calls.opened == 1;
		assert calls.reloaded == 2;
		assert calls.actions == "OpenConfig ReloadConfig ReloadConfig ";
		assert calls.fatal == "";
		m.hosted(Action.Copy);
		assert calls.fatal.includes("the window does not run Copy");
	}).ok;
}

test "a hovered link is shown and the hand cursor set when a frame reports it, and both drop with it" {
	assert onTerm("see https://b.io. ok", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		assert !calls.hand && calls.handSets == 0;
		m.io.move(hitWith(8, 0, modSet(OPEN_MOD)), false);
		m.refresh();
		assert calls.hand && calls.handSets == 1;
		assert m.view.hover !== null;
		m.refresh();
		assert calls.handSets == 1;
		m.io.move(hitWith(8, 0, NO_MODS), false);
		m.refresh();
		assert !calls.hand && calls.handSets == 2;
		assert m.view.hover === null;
	}, 40, 5).ok;
}

test "a shell's marks call the config's onCommandDone and onPrompt in order, and a failing hook is a notice" {
	const marks = "\x1b]133;C\x07\x1b]133;D;1\x07\x1b]133;A\x07";
	assert onFresh(marks, (t: Term, sink: Sink): void => {
		const heard: Written = { sent: [] };
		const hook: ShellHook = {
			prompted: (pane: HookPane, at: int32): Result<void, string> => {
				heard.sent.push("prompt");
				return Result.err("onPrompt in config.ms failed: boom");
			},
			commandDone: (
				pane: HookPane,
				done: CommandDone,
			): Result<void, string> => {
				heard.sent.push(
					`done ${done.exitCode ?? -1} ${done.durationMs !== null}`,
				);
				return Result.ok(null);
			},
		};
		const m = paneWith(Io.open(t), noCalls(), timingAt(0), NO_HOOK, hook);
		m.refresh();
		assert heard.sent.join("|") == "done 1 true|prompt", heard.sent.join("|");
		assert m.notice.text == "onPrompt in config.ms failed: boom";
	}).ok;
}

const FAILED_COMMAND = "\x1b]133;A\x07$ false\r\n" +
	"\x1b]133;C\x07oops\r\n\x1b]133;D;1\x07\x1b]133;A\x07$ ";

test "a command-done mark whose hook decorates posts the decoration to the shell and schedules a refresh" {
	assert onFresh(FAILED_COMMAND, (t: Term, sink: Sink): void => {
		let ids: Vec<int32> = [];
		const hook: ShellHook = {
			prompted: (pane: HookPane, at: int32): Result<void, string> =>
				Result.ok(null),
			commandDone: (
				pane: HookPane,
				done: CommandDone,
			): Result<void, string> => {
				const prompt = done.prompt;
				const tint: RowTint = { fg: null, bg: { r: 58, g: 28, b: 36 } };
				if (prompt !== null) {
					ids.push(pane.decorate(prompt, done.end, tint));
				}
				return Result.ok(null);
			},
		};
		const scheduled: Scheduled = { runs: [] };
		const io = Io.open(t);
		const m = paneWith(io, noCalls(), timingCounting(scheduled), NO_HOOK, hook);
		m.refresh();
		assert ids.length == 1 && ids[0] == 1;
		assert t.decor.decorations.length == 1;
		assert t.decor.decorations[0].id == 1;
		assert scheduled.runs.length >= 1;
		for (const run of scheduled.runs) { run(); }
		assert m.view.grid.at(0).line.runs[0].bg.r == 58;
		assert m.view.grid.at(2).line.runs[0].bg.r != 58;
	}).ok;
}

test "a command-done mark whose hook annotates posts the annotation to the shell and schedules a refresh" {
	assert onFresh(FAILED_COMMAND, (t: Term, sink: Sink): void => {
		let ids: Vec<int32> = [];
		const hook: ShellHook = {
			prompted: (pane: HookPane, at: int32): Result<void, string> =>
				Result.ok(null),
			commandDone: (
				pane: HookPane,
				done: CommandDone,
			): Result<void, string> => {
				const prompt = done.prompt;
				const note: RowNote = { text: "exit 1", fg: null, bg: null };
				if (prompt !== null) {
					ids.push(pane.decorate(prompt, done.end, { fg: null, bg: null }));
					ids.push(pane.annotate(prompt, note));
				}
				return Result.ok(null);
			},
		};
		const scheduled: Scheduled = { runs: [] };
		const io = Io.open(t);
		const m = paneWith(io, noCalls(), timingCounting(scheduled), NO_HOOK, hook);
		m.refresh();
		assert ids.length == 2 && ids[0] == 1 && ids[1] == 2;
		assert t.decor.annotations.length == 1;
		assert t.decor.annotations[0].id == 2;
		assert scheduled.runs.length >= 1;
		for (const run of scheduled.runs) { run(); }
		assert m.view.text(0).endsWith("exit 1"), m.view.text(0);
		assert !m.view.text(1).includes("exit"), m.view.text(1);
	}).ok;
}

test "a frame planned for a larger grid than the view now has is dropped, and the next frame paints" {
	assert onFresh("abc", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		const rows = m.view.grid.length() as int32;
		assert rows > 2;
		m.view.fitRows(2);
		m.refresh();
		assert calls.noted == "";
		assert calls.fatal == "";
		m.fitGrid(t.cols, 2, 8, 16);
		assert calls.noted == "";
		assert m.view.text(0) == "abc";
		m.closePane();
	}).ok;
}

test "a closed pane clears its timers and arms none again, and its cursor stops blinking" {
	assert onFresh("abc\x1b[?2026h", (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		m.cursor.focused = true;
		m.refresh();
		assert m.holdTimer !== null;
		m.cursor.showCursor({ x: 0, y: 0, wide: false }, {
			visible: true,
			shape: CursorShape.Block,
			blinking: true,
		});
		assert m.cursor.blinkTimer !== null;
		m.closePane();
		assert m.holdTimer === null;
		assert m.cursor.blinkTimer === null;
		m.refresh();
		assert m.holdTimer === null;
		assert m.stats.tally.refreshes == 1;
		m.fitGrid(10, 5, 8, 16);
		assert m.sizeTimer === null;
	}).ok;
}

test "a pane tells the window when its view moves between the end, history and the alternate screen, or its selection changes" {
	let shown = "";
	for (let i = 0; i < 60; i++) { shown += `line ${i}\r\n`; }
	assert onFresh(shown, (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		const atEnd = (r: ScrollReport): boolean => r.offset + r.len >= r.total;
		assert calls.changes == 1;
		assert m.scroll !== null && atEnd(m.scroll);
		m.refresh();
		assert calls.changes == 1;
		const s = t.session;
		assert s !== null;
		if (s === null) { return; }
		s.vt.scrollLines(-3);
		m.refresh();
		assert calls.changes == 2;
		assert m.scroll !== null && !atEnd(m.scroll);
		const offset = m.scroll?.offset ?? -1;
		s.vt.scrollLines(-1);
		m.refresh();
		assert calls.changes == 2;
		assert m.scroll !== null && m.scroll.offset == offset - 1;
		const marked: Marked = {
			range: { start: { row: 1, col: 0 }, end: { row: 1, col: 3 } },
			block: false,
		};
		assert s.vt.selectionSet(marked).ok;
		m.refresh();
		assert calls.changes == 3;
		assert m.selected !== null && m.selected.range.end.col == 3;
	}).ok;
}
