import { paneEnv } from "../../controller/ptySpec";
import { closed, opened } from "../../controller/shell";
import { TermError } from "../../controller/term";
import { ProgramReport } from "../../vt/programStatus";
import { PaneContext } from "../../workspace/paneContext";
import { CellRect, PaneId } from "../../workspace/tree";
import {
	HOLDER_SILENT,
	HeldTerm,
	HolderLink,
	adoptTerm,
	endHeldTerm,
	resizeHeld,
	spawn,
} from "../holderLink";
import { HeldExit, PreviousMode } from "../holderProtocol";
import { contextChanged } from "./metadata";
import { drain } from "./output";
import { savedScreen } from "./savedScreens";
import {
	HostedPane,
	PaneHost,
	paneOf,
	paneOn,
	resize,
	shellFor,
} from "./state";
import { SCOPE_ENV, scopeOf } from "./sweep";

export function heldTerm(this h: PaneHost, pane: HostedPane): HeldTerm {
	return {
		output: (bytes: uint8[]): void => {
			const first = pane.fed + 1;
			pane.fed += bytes.length as uint64;
			pane.shell.feed(first, pane.fed, [...bytes]);
			if (h.paneOf(pane.id) === pane) { h.drain(pane); }
		},
		exited: (exit: HeldExit): void => {
			pane.ended = true;
			const signal = exit.signal ?? 0;
			pane.shell.exited(exit.code ?? 128 + signal, signal);
			if (h.paneOf(pane.id) === pane) { h.drain(pane); }
		},
	};
}

// The program runs in the holder: its output feeds this pane's screen as a
// local read would, and the screen's replies go back to it as input.
export async function startHeld(
	this h: PaneHost,
	link: HolderLink,
	id: PaneId,
	rect: CellRect,
	cwd: string | null,
): Promise<TermError | null> {
	const shell = h.shellFor(id, cwd, true);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	shell.fit(rect.cols, rect.rows, 0, 0);
	const pane = paneOn(id, shell, link);
	const started = await link.spawn(
		id as uint32,
		{
			commandLine: h.launch.command,
			cols: rect.cols,
			rows: rect.rows,
			cwd: cwd,
			cellWidth: 0,
			cellHeight: 0,
			shellScripts: h.launch.shellScripts,
			env: [
				...paneEnv(id as int32),
				`${SCOPE_ENV}=${scopeOf(link.path, id as uint32)}`,
			],
		},
		h.heldTerm(pane),
	);
	if (!started.ok) {
		await closed(shell);
		if (started.error == HOLDER_SILENT) { return TermError.HolderSilent; }
		h.sink.failed(
			id,
			`the holder did not start the program: ${started.error}`,
		);
		return TermError.PtyOpenFailed;
	}
	pane.link = started.value;
	if (h.cancelled.includes(id)) {
		started.value.endHeldTerm(id as uint32);
		await closed(shell);
		return null;
	}
	h.panes.push(pane);
	h.drain(pane);
	return null;
}

const STANDS_IN = "The process that runs this pane's program does not answer.\r\n" +
	"The program comes back here when it does; closing the pane ends it.\r\n";

function recallPrograms(pane: HostedPane, kept: PaneContext): void {
	pane.context.value.programs = [...kept.programs];
	pane.context.value.turns = kept.turns;
	pane.context.value.seen = kept.seen < kept.turns ? kept.seen : kept.turns;
}

export async function standIn(
	this h: PaneHost,
	link: HolderLink,
	id: PaneId,
	rect: CellRect,
	kept: PaneContext | null,
): Promise<TermError | null> {
	const shell = h.shellFor(id, null, true, {
		native: false,
		cols: rect.cols,
		rows: rect.rows,
		bytes: [...STANDS_IN.asBytes()],
	});
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	shell.fit(rect.cols, rect.rows, 0, 0);
	const pane = paneOn(id, shell, link);
	if (kept !== null) { recallPrograms(pane, kept); }
	h.panes.push(pane);
	return null;
}

// A terminal the holder kept across the last server: its screen comes back from
// the snapshot the last server saved on a handover (exact), or else from the
// holder's tail; full-screen programs repaint after a tail. The pane also gets
// back what its kept context recorded of the program (its status reports, ended
// and seen turns), which the screen does not carry; without a handover the tail
// repeats reports that context already counted.
export async function adoptHeld(
	this h: PaneHost,
	link: HolderLink,
	id: PaneId,
	rect: CellRect,
	kept: PaneContext | null = null,
): Promise<TermError | null> {
	const handover = link.welcome?.previous == PreviousMode.Handover;
	const saved = h.savedScreen(id, handover, rect);
	const shell = h.shellFor(id, null, true, saved);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	const pane = paneOn(id, shell, link);
	const waiting = link.adoptTerm(id as uint32, h.heldTerm(pane));
	if (waiting === null) {
		await closed(shell);
		return TermError.PtyOpenFailed;
	}
	shell.fit(waiting.cols, waiting.rows, 0, 0);
	if (kept !== null) {
		const programs: ProgramReport[] = [...kept.programs];
		const replaying = !handover && waiting.bytes.length > 0;
		shell.restorePrograms(move programs, kept.turns, replaying);
		recallPrograms(pane, kept);
	}
	h.panes.push(pane);
	if (waiting.bytes.length > 0) { h.heldTerm(pane).output(waiting.bytes); }
	const exit = waiting.exit;
	if (exit !== null) { h.heldTerm(pane).exited(exit); }
	h.resize(id, rect.cols, rect.rows);
	if (saved === null && exit === null && rect.rows > 1) {
		link.resizeHeld(id as uint32, {
			cols: rect.cols,
			rows: rect.rows - 1,
			cellWidth: 0,
			cellHeight: 0,
		});
		link.resizeHeld(id as uint32, {
			cols: rect.cols,
			rows: rect.rows,
			cellWidth: 0,
			cellHeight: 0,
		});
	}
	const _metadata = h.contextChanged(pane);
	return null;
}
