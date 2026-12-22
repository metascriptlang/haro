import {
	fit,
	settleSize,
	shutdown,
} from "../../src/controller/term";
import { sendInput } from "../../src/controller/termInput";
import { Axis, panes } from "../../src/workspace/tree";
import {
	CommandKind,
	DEFAULT_DIVIDER_CELLS,
	Workspace,
	apply,
	create,
} from "../../src/workspace/workspace";
import {
	BenchPane,
	COLS,
	ROWS,
	drainOnce,
	localPane,
	rectOf,
} from "./panes";
import { expect } from "./watch";

export const SETUP_TIMEOUT_MS: float64 = 20000;

export function bytesOf(text: string): Vec<uint8> {
	return [...text.asBytes()];
}

export interface Driver {
	panes: BenchPane[];
	input: (p: BenchPane, bytes: Vec<uint8>) => void;
	poll: (focus: BenchPane) => Promise<Result<void, string>>;
	split: () => Promise<Result<BenchPane, string>>;
	close: () => Promise<Result<float64, string>>;
	reseeds: () => int32;
	busyMs: () => float64;
	takeLongestMs: () => float64;
}

export function localDriver(): Result<Driver, string> {
	const made = Workspace.create(DEFAULT_DIVIDER_CELLS);
	if (!made.ok) { return Result.err(`workspace: ${made.error.toString()}`); }
	const ws = made.value;
	const tabbed = ws.apply({ kind: CommandKind.NewTab }, COLS, ROWS);
	if (!tabbed.ok) { return Result.err(`new tab: ${tabbed.error.toString()}`); }
	const first = ws.tabs[0].root.panes()[0];
	const opened = try localPane(first.id, first.rect);
	const all: BenchPane[] = [opened];
	const split = async (): Promise<Result<BenchPane, string>> => {
		const events = ws.apply(
			{ kind: CommandKind.Split, pane: first.id, axis: Axis.SideBySide },
			COLS,
			ROWS,
		);
		if (!events.ok) { return Result.err(`split: ${events.error.toString()}`); }
		const placed = ws.tabs[0].root.panes();
		const kept = rectOf(ws.tabs, first.id);
		if (kept === null) { return Result.err("split lost the first pane"); }
		const _fitted = opened.term.fit(kept.cols, kept.rows);
		const _settled = opened.term.settleSize();
		const second = placed[placed.length - 1];
		const p = try localPane(second.id, second.rect);
		all.push(p);
		return Result.ok(p);
	};
	return Result.ok({
		panes: all,
		input: (p: BenchPane, bytes: Vec<uint8>): void => {
			const _sent = p.term.sendInput(bytes);
		},
		poll: async (focus: BenchPane): Promise<Result<void, string>> => {
			let any = false;
			for (const p of all) {
				const s = p.term.session;
				if (s === null) { continue; }
				const ready = s.pty.wait(0);
				if (ready.ok && ready.value) {
					const _more = try drainOnce(p);
					any = true;
				}
			}
			const s = focus.term.session;
			if (!any && s !== null) { const _ready = s.pty.wait(1); }
			return Result.ok(null);
		},
		split: split,
		close: async (): Promise<Result<float64, string>> => {
			for (const p of all) { p.term.shutdown(); }
			return Result.ok(0);
		},
		reseeds: (): int32 => 0,
		busyMs: (): float64 => 0,
		takeLongestMs: (): float64 => 0,
	});
}

export async function waitFor(
	d: Driver,
	focus: BenchPane,
	done: () => boolean,
	timeoutMs: float64,
): Promise<Result<boolean, string>> {
	const deadline = performance.now() + timeoutMs;
	while (!done()) {
		if (performance.now() > deadline) { return Result.ok(false); }
		try await d.poll(focus);
	}
	return Result.ok(true);
}

export async function pause(
	d: Driver,
	focus: BenchPane,
	ms: float64,
): Promise<Result<void, string>> {
	const until = performance.now() + ms;
	const _waited = try await waitFor(
		d,
		focus,
		(): boolean => performance.now() >= until,
		ms + 1000,
	);
	return Result.ok(null);
}

export async function run(
	d: Driver,
	p: BenchPane,
	command: string,
	mark: string,
	timeoutMs: float64,
): Promise<Result<float64, string>> {
	p.watch.expect(bytesOf(mark));
	const at = performance.now();
	d.input(p, bytesOf(command));
	const seen = try await waitFor(
		d,
		p,
		(): boolean => p.watch.heldAt >= 0,
		timeoutMs,
	);
	if (!seen) { return Result.err(`no ${mark} after ${command.trim()}`); }
	return Result.ok(p.watch.heldAt - at);
}

export async function answering(
	d: Driver,
	p: BenchPane,
): Promise<Result<void, string>> {
	const _ready = try await run(
		d,
		p,
		"echo R''EADY\n",
		"READY",
		SETUP_TIMEOUT_MS,
	);
	return Result.ok(null);
}
