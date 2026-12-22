import { Where } from "../../../../controller/io";
import { Term } from "../../../../controller/term";
import {
	Sink,
	onFresh,
	onRefused,
	onTerm,
} from "../../../../controller/terminalRig";
import { PtyError } from "../../../../pty/transport";
import { failed } from "./paneFailures";
import { refresh } from "./paneRefresh";
import { noCalls, paneOf } from "./paneRig";

test "an internal failure while the shell runs is a notice logged once, and the shell keeps running" {
	assert onTerm("ready", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.refresh();
		m.failed(Where.Key, "EncodeFailed");
		m.failed(Where.Key, "EncodeFailed");
		assert calls.fatal == "";
		assert calls.noted == "key: EncodeFailed\n";
		assert m.notice.text.endsWith("key: EncodeFailed");
		assert t.session !== null;
	}).ok;
}

test "a shell that did not start because its command is blank says so" {
	assert onRefused(PtyError.OpenBlankCommand, (t: Term): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.io.fit(20, 3, 0, 0);
		m.refresh();
		assert m.notice.text.includes("command is blank"), m.notice.text;
		assert calls.fatal == "";
	}).ok;
}

test "an internal failure before the shell started is fatal" {
	assert onFresh("", (t: Term, sink: Sink): void => {
		const calls = noCalls();
		const m = paneOf(t, calls);
		m.failed(Where.Fit, "SessionStartFailed");
		assert calls.fatal == "fit: SessionStartFailed";
		assert calls.noted == "";
	}).ok;
}
