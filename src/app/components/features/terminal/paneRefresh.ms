import { Clipboard } from "../../../../../../neon/src/api/clipboard";
import { commandOf } from "../../../../command/command";
import { HookPane } from "../../../../config/hookPane";
import { Asks } from "../../../../controller/controls";
import { Exit, IoFrame, Where } from "../../../../controller/io";
import { FrameRows } from "../../../../controller/rows";
import { exitCodeText } from "../../../../controller/term";
import { Frame, SelectionChange } from "../../../../controller/termFrame";
import { RowNote, RowTint } from "../../../../grid/lines";
import { Action } from "../../../../input/bindings";
import { ScrollReport, ShellMark, ShellStep } from "../../../../vt/vt";
import { hexOf } from "../../../colorText";
import { accepts, paint, showHover } from "../../../frame";
import { mark, noteApplied, noteKey } from "../../../stats";
import { showCursor } from "../../content/cursor";
import { showPending } from "../paste/pasteDialogModel";
import { failed, reported } from "./paneFailures";
import { PaneModel, notify } from "./paneModel";

const HOLD_RECHECK_MS = 100;
const AUTOSCROLL_MS = 15;

export function refresh(this m: PaneModel): void {
	if (m.closed) { return; }
	m.stats.tally.refreshes += 1;
	m.io.frame(
		(got: IoFrame): void => { m.applied(got); },
		(error: string): void => { m.failed(Where.Output, error); },
	);
}

export function scheduleRefresh(this m: PaneModel): void {
	m.timing.schedule((): void => { m.refresh(); });
}

function watchHold(this m: PaneModel): void {
	if (m.closed || m.holdTimer !== null) { return; }
	m.holdTimer = setTimeout((): void => {
		m.holdTimer = null;
		m.refresh();
	}, HOLD_RECHECK_MS);
}

function autoscrollSoon(this m: PaneModel): void {
	if (m.closed || m.scrollTimer !== null || !m.autoscrolling) { return; }
	m.scrollTimer = setTimeout((): void => {
		m.scrollTimer = null;
		m.io.autoscroll();
		m.refresh();
	}, AUTOSCROLL_MS);
}

function compressAfter(this m: PaneModel, delayMs: number): void {
	if (m.closed) { return; }
	const pending = m.compressTimer;
	if (pending !== null) { clearTimeout(pending); }
	m.compressTimer = setTimeout((): void => {
		m.compressTimer = null;
		m.io.compress(
			(nextMs: number | null): void => {
				if (nextMs !== null) { m.compressAfter(nextMs); }
			},
			(error: string): void => { m.failed(Where.Output, error); },
		);
	}, delayMs);
}

function copyToClipboard(this m: PaneModel, text: string): void {
	try {
		Clipboard.setString(text);
	} catch (e) {
		m.report.note(`copy failed: ${e}`);
		m.notify(`Haro could not copy to the clipboard: ${e}`);
	}
}

export function hosted(this m: PaneModel, action: Action): void {
	if (commandOf(action) !== null) {
		m.desktop.windowAction(action);
		return;
	}
	m.failed(Where.Key, `the window does not run ${action.toString()}`);
}

function answerAsks(this m: PaneModel, asks: Asks): void {
	const copy = asks.copy;
	if (copy !== null) { m.copyToClipboard(copy); }
	for (const uri of asks.opens) { m.desktop.openLink(uri); }
	for (let i = 0; i < asks.reads; i++) {
		Clipboard.getString().then((text: string): void => {
			m.io.pasted(text);
			m.refresh();
		}).catch((e: Error): void => {
			m.report.note(`paste failed: ${e}`);
			m.notify(`Haro could not read the clipboard: ${e}`);
		});
	}
	for (const action of asks.actions) { m.hosted(action); }
	for (const named of asks.views) { m.desktop.viewCommand(named); }
	if (asks.close) { m.hosted(Action.CloseWindow); }
}

export function hookPane(this m: PaneModel): HookPane {
	return {
		send: (text: string): void => { m.io.text(text, m.timing.clock()); },
		notify: (title: string, body: string): void => {
			m.desktop.notify(title, body);
		},
		decorate: (from: int32, to: int32, tint: RowTint): int32 => {
			m.decorations += 1;
			const id = m.decorations;
			m.io.decorate({ id: id, from: from, to: to, tint: tint });
			m.scheduleRefresh();
			return id;
		},
		undecorate: (id: int32): void => {
			m.io.undecorate(id);
			m.scheduleRefresh();
		},
		annotate: (at: int32, note: RowNote): int32 => {
			m.decorations += 1;
			const id = m.decorations;
			m.io.annotate({ id: id, at: at, note: note });
			m.scheduleRefresh();
			return id;
		},
		unannotate: (id: int32): void => {
			m.io.unannotate(id);
			m.scheduleRefresh();
		},
	};
}

function marked(this m: PaneModel, mark: ShellMark): void {
	const ran = mark.step === ShellStep.CommandDone
		? m.shellHook.commandDone(m.hookPane(), mark.done)
		: m.shellHook.prompted(m.hookPane(), mark.at);
	if (!ran.ok) { m.notify(ran.error); }
}

function retitle(this m: PaneModel): void {
	m.desktop.setTitle(m.title, m.belled);
}

enum ScrollPlace {
	End,
	History,
	Alternate,
}

function placeOf(r: ScrollReport): ScrollPlace {
	if (r.alternate) { return ScrollPlace.Alternate; }
	return r.offset + r.len >= r.total ? ScrollPlace.End : ScrollPlace.History;
}

function reportState(
	this m: PaneModel,
	scroll: ScrollReport | null,
	picked: SelectionChange | null,
): void {
	let changed = picked !== null;
	if (picked !== null) {
		m.selected = picked.marked;
		m.reaching = picked.ends;
	}
	if (scroll !== null) {
		const was = m.scroll;
		if (was === null || placeOf(was) != placeOf(scroll)) { changed = true; }
		m.scroll = scroll;
	}
	if (changed) { m.desktop.stateChanged(); }
}

function painted(this m: PaneModel, rows: FrameRows): void {
	const chars = m.view.paint(rows);
	const drawn = rows.rows.length as int32;
	m.stats.noteApplied(drawn, rows.scrolled, chars, m.timing.clock());
}

function shellEnded(this m: PaneModel, exit: Exit): void {
	if (exit.abnormal) {
		m.ended = exit;
		m.notify(`the shell exited with code ${exitCodeText(exit.code)} ` +
			"as it started: check command in config.ms, or --shell; " +
			"press any key to close");
		return;
	}
	if (exit.signal != 0) {
		m.ended = exit;
		m.notify(`the shell was killed by signal ${exit.signal}, ` +
			"press any key to close");
		return;
	}
	m.desktop.exited(exit.code);
}

function announce(this m: PaneModel, f: Frame): void {
	if (m.belled && m.cursor.focused) {
		m.belled = false;
		m.retitle();
	}
	const title = f.title;
	if (title !== null) {
		m.title = title;
		m.retitle();
	}
	if (m.cursor.focused) { return; }
	for (const n of f.notifications) { m.desktop.notify(n.title, n.body); }
	if (f.bells > 0) {
		m.belled = true;
		m.retitle();
		m.desktop.attention();
	}
}

function draw(this m: PaneModel, f: Frame): void {
	if (f.held) {
		m.stats.tally.held += 1;
		m.watchHold();
		return;
	}
	const stale = f.rows !== null && !m.view.accepts(f.rows!);
	if (f.rows !== null && !stale) { m.painted(f.rows!); }
	const colors = f.colors;
	if (colors !== null) {
		m.setBackground(colors.bg.hexOf());
		m.setForeground(colors.fg.hexOf());
		m.cursor.tint = colors.cursor ?? colors.fg;
	}
	if (!stale) { m.cursor.showCursor(f.cursor, f.look); }
}

function appliedFrame(this m: PaneModel, f: Frame): void {
	const copied = f.copied;
	if (copied !== null) { m.copyToClipboard(copied); }
	m.announce(f);
	for (const mark of f.shell) { m.marked(mark); }
	m.reportState(f.scroll, f.selection);
	m.draw(f);
}

function applied(this m: PaneModel, got: IoFrame): void {
	if (m.closed) { return; }
	m.shellStarted = got.started;
	for (const failure of got.failures) { m.reported(failure); }
	for (const launch of got.marks) { m.stats.mark(launch.name, launch.at); }
	if (got.keyAt >= 0) { m.stats.noteKey(got.keyAt); }
	const f = got.frame;
	if (f !== null) { m.appliedFrame(f); }
	if (got.hoverChanged) {
		m.view.showHover(got.hover);
		m.desktop.setHand(got.hover !== null);
	}
	m.dialog.showPending(got.pending, m.metrics.cellWidth(), m.layoutWidth);
	m.answerAsks(got.asks);
	m.autoscrolling = got.autoscroll;
	m.autoscrollSoon();
	const compressAfterMs = got.compressAfterMs;
	if (compressAfterMs !== null) { m.compressAfter(compressAfterMs); }
	if (got.again) { m.scheduleRefresh(); }
	if (f?.more ?? false) {
		m.stats.tally.more += 1;
		m.scheduleRefresh();
	}
	const exit = got.exit;
	if (exit !== null) { m.shellEnded(exit); }
}
