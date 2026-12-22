import { Term, drain, fit, openTerm } from "../../src/controller/term";
import { NativePty, spawn } from "../../src/pty/pty";
import { RemotePty, Seed, asPty, empty } from "../../src/pty/remote";
import { Pty, PtyError } from "../../src/pty/transport";
import { CellRect, PaneId, panes } from "../../src/workspace/tree";
import { Tab } from "../../src/workspace/workspace";
import { Watch, settle, watched } from "./watch";

export const COLS: int32 = 120;
export const ROWS: int32 = 40;
export const SHELL_COMMAND =
	"exec env PS1='PR> ' ENV= BASH_SILENCE_DEPRECATION_WARNING=1 /bin/sh -i";

export class BenchPane {
	id: PaneId;
	term: Term;
	watch: Watch;
	remote: RemotePty | null;
	sent: int32 = 0;
	predicting: boolean = false;
	predicted: int32 = 0;

	constructor(id: PaneId, term: Term, watch: Watch, remote: RemotePty | null) {
		this.id = id;
		this.term = term;
		this.watch = watch;
		this.remote = remote;
	}
}

export function localPane(
	id: PaneId,
	rect: CellRect,
): Result<BenchPane, string> {
	const w = new Watch();
	const opened = openTerm((cols: int32, rows: int32): Result<Pty, PtyError> => {
		const native = NativePty.spawn(SHELL_COMMAND, cols, rows);
		if (!native.ok) { return Result.err(native.error); }
		return Result.ok(watched(native.value, w));
	});
	if (!opened.ok) { return Result.err(`open: ${opened.error.toString()}`); }
	const fitted = opened.value.fit(rect.cols, rect.rows);
	if (!fitted.ok) { return Result.err(`fit: ${fitted.error.toString()}`); }
	return Result.ok(new BenchPane(id, opened.value, w, null));
}

export function remotePane(
	id: PaneId,
	seed: Seed,
	rect: CellRect,
): Result<BenchPane, string> {
	const w = new Watch();
	const remote = RemotePty.empty();
	const opened = openTerm((cols: int32, rows: int32): Result<Pty, PtyError> => {
		return Result.ok(watched(remote.asPty(), w));
	});
	if (!opened.ok) { return Result.err(`open: ${opened.error.toString()}`); }
	opened.value.seed = seed;
	const fitted = opened.value.fit(rect.cols, rect.rows);
	if (!fitted.ok) { return Result.err(`fit: ${fitted.error.toString()}`); }
	return Result.ok(new BenchPane(id, opened.value, w, remote));
}

export function rectOf(tabs: Tab[], id: PaneId): CellRect | null {
	for (const tab of tabs) {
		for (const p of tab.root.panes()) {
			if (p.id == id) { return p.rect; }
		}
	}
	return null;
}

export function drainOnce(p: BenchPane): Result<boolean, string> {
	const drained = p.term.drain();
	if (!drained.ok) { return Result.err(`drain: ${drained.error.toString()}`); }
	p.watch.settle();
	return Result.ok(drained.value);
}
