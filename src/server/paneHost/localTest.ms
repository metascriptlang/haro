import { ensureDir, exists, fileSize, readFile, remove } from "std/fs";
import { IoFrame } from "../../controller/io";
import { cwd } from "std/process";
import { Axis, PaneId } from "../../workspace/tree";
import {
	CommandKind,
	Direction,
	EventKind,
	Workspace,
	WorkspaceCommand,
	WorkspaceEvent,
	apply,
	create,
} from "../../workspace/workspace";
import {
	PaneHost,
	PaneHostError,
	PaneSink,
	apply as applyEvent,
	busy,
	closeAll,
	holding,
	open,
	paneOf,
	pwd,
	release,
	snapshot,
	title,
	wake,
	write,
} from "./index";
import { MAX_SCREEN_BYTES, ScreenFormat } from "../protocol";
import { screenText } from "../screenRig";

when (!windows) {
	const COLS: int32 = 81;
	const ROWS: int32 = 24;
	const WAIT_MS: float64 = 5000;

	interface Seen {
		printed: Map<int32, string>;
		seqs: Map<int32, int64>;
		outputs: int32;
		gaps: string;
		exits: string;
		fatal: string;
	}

	function fresh(): Seen {
		return { printed: new Map(), seqs: new Map(), outputs: 0, gaps: "", exits: "", fatal: "" };
	}

	class Room { open: boolean = true; }

	function sinkOf(seen: Seen, room: Room = new Room()): PaneSink {
		return {
			output: (pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64): void => {
				const id = pane as int32;
				seen.outputs += 1;
				const last = seen.seqs.get(id) ?? 0;
				if (seq != last + 1) { seen.gaps += `${id}:${last}->${seq} `; }
				seen.seqs.set(id, seq);
				seen.printed.set(id, (seen.printed.get(id) ?? "") + bytes.asString());
			},
			exit: (pane: PaneId, code: int32): void => { seen.exits += `${pane as int32}:${code} `; },
			failed: (pane: PaneId, failure: string): void => {
				seen.fatal += `${pane as int32}: ${failure}\n`;
			},
			room: (pane: PaneId): boolean => room.open,
			changed: (): void => {},
			replaced: (pane: PaneId): void => {},
		};
	}

	async function woken(h: PaneHost): Promise<void> {
		h.wake();
		await sleepAsync(1);
	}

	function dirNamed(name: string, seen: Seen): string {
		const dir = `${cwd()}/out/${name}`;
		if (!ensureDir(dir).ok) { seen.fatal += `${dir} was not made\n`; }
		return dir;
	}

	function hostIn(start: string, seen: Seen, room: Room = new Room()): PaneHost {
		return PaneHost.open(
			{ command: "sh", shellScripts: null, startIn: start, originCwd: true },
			sinkOf(seen, room),
		);
	}

	async function ran(
		w: Workspace,
		h: PaneHost,
		c: WorkspaceCommand,
		seen: Seen,
	): Promise<WorkspaceEvent[]> {
		const events = w.apply(c, COLS, ROWS);
		if (!events.ok) {
			seen.fatal += `${c.kind.toString()}: ${events.error.toString()}\n`;
			return [];
		}
		for (const e of events.value) {
			const refused = await h.applyEvent(e);
			if (refused !== null) { seen.fatal += `${e.kind.toString()}: ${refused.toString()}\n`; }
		}
		return events.value;
	}

	function printedBy(seen: Seen, id: int32): string {
		return seen.printed.get(id) ?? "";
	}

	async function prints(h: PaneHost, seen: Seen, id: int32, wanted: string): Promise<boolean> {
		const start: float64 = performance.now();
		while (performance.now() - start < WAIT_MS) {
			await woken(h);
			if (printedBy(seen, id).includes(wanted)) { return true; }
		}
		return false;
	}

	function typed(h: PaneHost, id: int32, text: string): boolean {
		return h.write(id as PaneId, [...text.asBytes()]);
	}

	test "two panes each forward their own pty bytes in seq order, take written input, start in the origin's cwd and see a resize" {
		const seen = fresh();
		const start = dirNamed("hostStart", seen);
		const moved = dirNamed("hostMoved", seen);
		const w = Workspace.create({ cols: 1, rows: 1 });
		assert w.ok;
		if (!w.ok) { return; }
		const ws = w.value;
		const h = hostIn(start, seen);

		const _tab = await ran(ws, h, { kind: CommandKind.NewTab }, seen);
		assert typed(h, 1, "printf 'one%sone\\n' -\r");
		assert await prints(h, seen, 1, "one-one");
		assert typed(h, 1, `cd ${moved}; printf '\\033]7;file://localhost%s\\007' "$PWD"\r`);
		const waited: float64 = performance.now();
		while ((await h.pwd(1 as PaneId)) != `file://localhost${moved}` && performance.now() - waited < WAIT_MS) {
			await woken(h);
		}
		assert (await h.pwd(1 as PaneId)) == `file://localhost${moved}`;

		const _split = await ran(ws, h, { kind: CommandKind.Split, pane: 1 as PaneId, axis: Axis.SideBySide, before: false }, seen);
		assert h.paneOf(2 as PaneId) !== null;
		assert typed(h, 2, "printf 'two%stwo\\n' \"$PWD\"\r");
		assert await prints(h, seen, 2, `two${moved}two`);
		assert !printedBy(seen, 1).includes(`two${moved}two`);
		assert !printedBy(seen, 2).includes("one-one");

		const resized = await ran(ws, h, { kind: CommandKind.Resize, direction: Direction.Left, cells: 5 }, seen);
		let cols: int32 = -1;
		for (const e of resized) {
			if (e.kind == EventKind.PaneResized && e.pane == (2 as PaneId)) { cols = e.rect.cols; }
		}
		assert cols > 0;
		assert typed(h, 2, "echo size-$(stty size | tr ' ' x)\r");
		assert await prints(h, seen, 2, `size-${ROWS}x${cols}`);

		assert typed(h, 2, "printf '\\033]2;named\\007'\r");
		const titled: float64 = performance.now();
		while ((await h.title(2 as PaneId)) != "named" && performance.now() - titled < WAIT_MS) {
			await woken(h);
		}
		assert (await h.title(2 as PaneId)) == "named";

		assert seen.gaps == "", seen.gaps;
		assert (seen.seqs.get(1) ?? 0) > 0 && (seen.seqs.get(2) ?? 0) > 0;
		const _closed = await ran(ws, h, { kind: CommandKind.ClosePane, pane: 2 as PaneId }, seen);
		assert h.paneOf(2 as PaneId) === null;
		assert !h.write(2 as PaneId, [0x61]);
		await h.closeAll();
		assert seen.fatal == "", seen.fatal;
	}

	test "a pane the sink has no room for keeps its output in the pty until released" {
		const seen = fresh();
		const dir = dirNamed("hostHeld", seen);
		const w = Workspace.create({ cols: 1, rows: 1 });
		assert w.ok;
		if (!w.ok) { return; }
		const room = new Room();
		const h = hostIn(dir, seen, room);
		const _tab = await ran(w.value, h, { kind: CommandKind.NewTab }, seen);
		assert typed(h, 1, "echo ready\r");
		assert await prints(h, seen, 1, "ready");
		room.open = false;
		assert typed(h, 1, "printf 'held%sback\\n' -\r");
		await sleepAsync(300);
		await woken(h);
		assert !printedBy(seen, 1).includes("held-back");
		assert h.holding();
		room.open = true;
		h.release();
		assert await prints(h, seen, 1, "held-back");
		assert !h.holding();
		assert seen.gaps == "", seen.gaps;
		await h.closeAll();
		assert seen.fatal == "", seen.fatal;
	}

	class Done { at: float64 = -1; }

	test "input reaches the shell while its pane's actor is still busy with earlier work" {
		const seen = fresh();
		const dir = dirNamed("hostBypass", seen);
		const marker = `${dir}/typed`;
		if (exists(marker)) { const _removed = remove(marker); }
		const w = Workspace.create({ cols: 1, rows: 1 });
		assert w.ok;
		if (!w.ok) { return; }
		const h = hostIn(dir, seen);
		const _tab = await ran(w.value, h, { kind: CommandKind.NewTab }, seen);
		const pane = h.paneOf(1 as PaneId);
		assert pane !== null;
		if (pane === null) { return; }
		const stamp = "perl -MTime::HiRes=time -e 'printf \"%.0f\", time * 1000'";
		assert typed(h, 1, `yes & read line; ${stamp} > ${marker}\r`);
		assert await prints(h, seen, 1, "y\r\ny\r\ny\r\n");
		const frames: Promise<IoFrame | null>[] = [];
		for (let i = 0; i < 60; i++) { frames.push(pane.shell.frame()); }
		const busy = new Done();
		Promise.all(frames).then((all: (IoFrame | null)[]): void => { busy.at = Date.now(); });
		assert typed(h, 1, "go\r");
		const _frames = await Promise.all(frames);
		const waited: float64 = performance.now();
		while (fileSize(marker) <= 0 && performance.now() - waited < WAIT_MS) { await sleepAsync(5); }
		const read = readFile(marker);
		assert read.ok;
		const typedAt = read.ok ? parseFloat(read.value) : -1;
		assert typedAt > 0 && typedAt < busy.at, `the input reached the shell at ${typedAt}, the frames queued before it ended at ${busy.at}`;
		await h.closeAll();
		assert seen.fatal == "", seen.fatal;
	}

	test "a pane is busy while a job runs and reports its shell's exit code" {
		const seen = fresh();
		const dir = dirNamed("hostBusy", seen);
		const w = Workspace.create({ cols: 1, rows: 1 });
		assert w.ok;
		if (!w.ok) { return; }
		const h = hostIn(dir, seen);
		const _tab = await ran(w.value, h, { kind: CommandKind.NewTab }, seen);
		const id = 1 as PaneId;
		assert typed(h, 1, "echo ready\r");
		assert await prints(h, seen, 1, "ready");
		assert !(await h.busy(id));
		assert typed(h, 1, "sleep 3\r");
		const start: float64 = performance.now();
		let held = false;
		while (!held && performance.now() - start < WAIT_MS) {
			await woken(h);
			held = await h.busy(id);
		}
		assert held;
		assert typed(h, 1, "\x03");


		assert typed(h, 1, "exit 3\r");
		const waited: float64 = performance.now();
		while (seen.exits == "" && performance.now() - waited < WAIT_MS) { await woken(h); }
		assert seen.exits == "1:3 ", seen.exits;
		await h.closeAll();
		assert seen.gaps == "", seen.gaps;
		assert seen.fatal == "", seen.fatal;
	}

	test "a pane's snapshot is native when it fits, VT bytes when native does not, and refused when neither does" {
		const seen = fresh();
		const dir = dirNamed("hostSnapshot", seen);
		const w = Workspace.create({ cols: 1, rows: 1 });
		assert w.ok;
		if (!w.ok) { return; }
		const h = hostIn(dir, seen);
		const _tab = await ran(w.value, h, { kind: CommandKind.NewTab }, seen);
		const id = 1 as PaneId;
		assert typed(h, 1, "printf 'snap%sshot\\n' -\r");
		assert await prints(h, seen, 1, "snap-shot");

		const native = await h.snapshot(id, ScreenFormat.Native, MAX_SCREEN_BYTES);
		assert native.ok;
		if (!native.ok) { return; }
		assert native.value.format == ScreenFormat.Native;
		assert screenText(native.value.format, native.value.bytes, COLS, ROWS).includes("snap-shot");

		const replayed = await h.snapshot(id, ScreenFormat.VtBytes, MAX_SCREEN_BYTES);
		assert replayed.ok;
		if (!replayed.ok) { return; }
		assert replayed.value.format == ScreenFormat.VtBytes;
		assert screenText(replayed.value.format, replayed.value.bytes, COLS, ROWS).includes("snap-shot");

		const vtSize = replayed.value.bytes.length;
		assert vtSize < native.value.bytes.length, `${vtSize} vs ${native.value.bytes.length}`;
		const fallen = await h.snapshot(id, ScreenFormat.Native, vtSize);
		assert fallen.ok && fallen.value.format == ScreenFormat.VtBytes;

		const tooLarge = await h.snapshot(id, ScreenFormat.Native, vtSize - 1);
		assert !tooLarge.ok && tooLarge.error == PaneHostError.SnapshotTooLarge;
		const unknown = await h.snapshot(9 as PaneId, ScreenFormat.Native, MAX_SCREEN_BYTES);
		assert !unknown.ok && unknown.error == PaneHostError.UnknownPane;
		await h.closeAll();
		assert seen.fatal == "", seen.fatal;
	}
}
