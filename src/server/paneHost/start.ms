import { isDir } from "std/fs";
import { recall } from "../../controller/context";
import { closed, localCwd, opened } from "../../controller/shell";
import { TermError } from "../../controller/term";
import { PaneContext } from "../../workspace/paneContext";
import { CellRect, PaneId } from "../../workspace/tree";
import { EventKind, WorkspaceEvent } from "../../workspace/workspace";
import { Greeting } from "../holderLink";
import { adoptHeld, standIn, startHeld } from "./held";
import { claimable, holder } from "./holders";
import { contextChanged } from "./metadata";
import { deliver } from "./output";
import {
	HolderStart,
	PaneHost,
	paneOf,
	paneOn,
	resize,
	shellFor,
	stop,
} from "./state";

async function cwdFor(
	this h: PaneHost,
	origin: PaneId | null,
): Promise<string | null> {
	const start = h.launch.startIn;
	if (!h.launch.originCwd || origin === null) { return start; }
	const from = h.paneOf(origin);
	if (from === null) { return start; }
	return (await localCwd(from.shell)) ?? start;
}

async function startLocal(
	this h: PaneHost,
	id: PaneId,
	origin: PaneId | null,
	rect: CellRect,
	kept: string,
): Promise<TermError | null> {
	const cwd =
		kept != "" && isDir(kept) ? kept : await h.cwdFor(origin ?? h.focused);
	const shell = h.shellFor(id, cwd, false);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	shell.fit(rect.cols, rect.rows, 0, 0);
	const first = await shell.output();
	const failed = first === null ? null : h.deliver(id, first);
	if (failed !== null) {
		await closed(shell);
		return failed;
	}
	const native = await shell.nativeId();
	const pane = paneOn(id, shell, null, native < 0 ? null : { id: native });
	h.panes.push(pane);
	const _metadata = h.contextChanged(pane);
	return null;
}

async function startHeldWith(
	this h: PaneHost,
	start: HolderStart,
	id: PaneId,
	origin: PaneId | null,
	rect: CellRect,
	kept: string,
): Promise<TermError | null> {
	const cwd =
		kept != "" && isDir(kept) ? kept : await h.cwdFor(origin ?? h.focused);
	let refused: TermError | null = TermError.HolderSilent;
	for (let tried = 0; tried < 2 && refused == TermError.HolderSilent; tried++) {
		const link = await h.holder(start);
		if (!link.ok) {
			h.sink.failed(id, `no holder for the program: ${link.error}`);
			return TermError.PtyOpenFailed;
		}
		if (h.cancelled.includes(id)) { return null; }
		refused = await h.startHeld(link.value, id, rect, cwd);
	}
	return refused;
}

async function start(
	this h: PaneHost,
	id: PaneId,
	origin: PaneId | null,
	rect: CellRect,
	kept: string = "",
	context: PaneContext | null = null,
	holder: string = "",
): Promise<TermError | null> {
	const claimed = h.claimable(id, holder);
	if (claimed !== null) {
		return await h.adoptHeld(claimed, id, rect, context);
	}
	const expected = h.expected.find(
		(g: Greeting): boolean => g.link.path == holder,
	) ?? null;
	if (expected !== null) {
		return await h.standIn(expected.link, id, rect, context);
	}
	const start = h.startHolder;
	if (start !== null) {
		h.starting.push(id);
		const refused = await h.startHeldWith(start, id, origin, rect, kept);
		h.starting = h.starting.filter((p: PaneId): boolean => p != id);
		h.cancelled = h.cancelled.filter((p: PaneId): boolean => p != id);
		return refused;
	}
	return await h.startLocal(id, origin, rect, kept);
}

// `holder` is the socket of the one that ran the pane's program last.
export async function reopen(
	this h: PaneHost,
	id: PaneId,
	rect: CellRect,
	kept: string,
	context: PaneContext | null = null,
	holder: string = "",
): Promise<TermError | null> {
	await h.stop(id);
	const refused = await h.start(id, null, rect, kept, context, holder);
	if (context !== null) { h.paneOf(id)?.context.recall(context); }
	return refused;
}

export async function apply(
	this h: PaneHost,
	e: WorkspaceEvent,
): Promise<TermError | null> {
	if (e.kind == EventKind.PaneOpened) {
		return await h.start(e.pane, e.origin, e.rect);
	}
	if (e.kind == EventKind.PaneResized) {
		h.resize(e.pane, e.rect.cols, e.rect.rows);
	} else if (e.kind == EventKind.PaneClosed) {
		await h.stop(e.pane);
	} else if (e.kind == EventKind.FocusChanged) {
		h.focused = e.pane;
	}
	return null;
}
