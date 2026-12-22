import { flush } from "../../../../../../neon/src/core/runtime";
import { defaults } from "../../../../config/config";
import { Io, open } from "../../../../controller/terminalIo";
import { Term } from "../../../../controller/term";
import {
	Sink,
	lines,
	offsetOf,
	onFresh,
	onTerm,
} from "../../../../controller/terminalRig";
import { hexOf } from "../../../colorText";
import { connectHost } from "./paneActions";
import { ConfigOutcome } from "./paneModel";
import {
	Board,
	Host,
	Scheduled,
	hostOf,
	loaded,
	noCalls,
	paneOf,
	paneWith,
	timingCounting,
	withClipboard,
} from "./paneRig";

test "a config change applies live except the shell it starts, which asks for a restart" {
	assert onFresh("", (t: Term, sink: Sink): void => {
		const m = paneOf(t, noCalls());
		const host: Host = {
			config: null,
			menu: null,
			closeRequest: null,
			wake: null,
		};
		m.connectHost(hostOf(host));
		const onConfig = host.config;
		assert onConfig !== null;
		if (onConfig !== null) {
			onConfig(loaded({ ...defaults(), background: { r: 1, g: 2, b: 3 } }));
			assert m.notice.text == "";
			flush();
			assert m.background() == hexOf({ r: 1, g: 2, b: 3 });
			const restart = "config.ms: command, workingDirectory and " +
				"shellIntegration apply when Haro restarts";
			onConfig(loaded({ ...defaults(), command: "other" }));
			assert m.notice.text == restart;
			onConfig(loaded({ ...defaults(), shellIntegration: false }));
			assert m.notice.text == restart;
			onConfig(loaded(defaults(), "bad key"));
			assert m.notice.text == "config.ms: bad key";
			onConfig({ outcome: ConfigOutcome.Refused, error: "syntax error" });
			assert m.notice.text == "config.ms: syntax error";
		}
	}).ok;
}

test "a menu item runs the action it is named for, and one that names no action is reported" {
	assert onFresh("", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		const host: Host = {
			config: null,
			menu: null,
			closeRequest: null,
			wake: null,
		};
		m.connectHost(hostOf(host));
		const menu = host.menu;
		assert menu !== null;
		if (menu !== null) {
			menu("increase_font_size");
			assert calls.actions == "IncreaseFontSize ";
			menu("open_config");
			menu("reload_config");
			assert calls.opened == 1 && calls.reloaded == 1;
			assert calls.actions == "IncreaseFontSize OpenConfig ReloadConfig ";
			assert calls.fatal == "";
			menu("quit_everything");
			assert m.notice.text.includes("names no action");
		}
	}).ok;
}

test "the Edit and Clear Scrollback menu items run the actions their chords run" {
	assert onTerm(lines(30) + "work$ ", (t: Term, sink: Sink): void => {
		const board: Board = { copied: [], offer: "", reads: 0 };
		const calls = noCalls();
		const m = paneOf(t, calls);
		const host: Host = {
			config: null,
			menu: null,
			closeRequest: null,
			wake: null,
		};
		m.connectHost(hostOf(host));
		const menu = host.menu;
		assert menu !== null;
		if (menu !== null) {
			withClipboard(board, (): void => {
				menu("select_all");
				menu("copy");
				menu("paste");
			});
			assert board.copied.length == 1;
			assert board.copied[0].startsWith("line 1\n");
			assert board.copied[0].includes("work$");
			assert board.reads == 1;
			assert offsetOf(t) > 0;
			menu("clear_scrollback");
			assert offsetOf(t) == 0;
			assert calls.fatal == "";
		}
	}).ok;
}

test "the host's wake drains the shell and refreshes on the scheduler; its close window menu item and close request ask to close" {
	assert onTerm("$ ", (t: Term, sink: Sink): void => {
		const scheduled: Scheduled = { runs: [] };
		const calls = noCalls();
		const m = paneWith(Io.open(t), calls, timingCounting(scheduled));
		const host: Host = {
			config: null,
			menu: null,
			closeRequest: null,
			wake: null,
		};
		m.connectHost(hostOf(host));
		const wake = host.wake;
		const menu = host.menu;
		assert wake !== null && menu !== null;
		if (wake !== null && menu !== null) {
			wake();
			assert scheduled.runs.length == 1;
			assert m.stats.tally.refreshes == 0;
			scheduled.runs[0]();
			assert m.stats.tally.refreshes == 1;
			assert calls.closed == 0;
			menu("close_window");
			assert calls.closed == 1;
			const closeRequest = host.closeRequest;
			assert closeRequest !== null;
			if (closeRequest !== null) { closeRequest(); }
			assert calls.closed == 2;
			assert calls.actions == "CloseWindow CloseWindow ";
		}
	}).ok;
}
