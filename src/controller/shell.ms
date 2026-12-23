import { ExitReason, stop } from "std/actor";
import { isDir } from "std/fs";
import { hostname } from "std/os";
import { cwd } from "std/process";
import { CellInk } from "../grid/lines";
import { Action } from "../input/bindings";
import { KeyEvent } from "../keys/keys";
import { argvOf } from "../pty/processes";
import {
	RemotePty,
	Seed,
	dropInbound,
	empty,
	exited,
	feed,
	held,
	takeTyped,
} from "../pty/remote";
import { SelectRequest } from "../select/select";
import { fileUri, isLocalHost } from "../term/pwd";
import { ProgramReport, restore, settle } from "../vt/programStatus";
import {
	Vt,
	nativeSnapshot,
	pwd,
	screenText,
	snapshot,
	title,
} from "../vt/vt";
import { Direction } from "../workspace/workspace";
import { Hit } from "./controls";
import { Drained, IoFrame, Settings, Where } from "./io";
import { MouseButton } from "./mouseButton";
import { heardOutput, hide, predict } from "./predict";
import { PtySpec, Spawned, openerOf } from "./ptySpec";
import { Annotation, Decoration, FrameRows, none } from "./rows";
import { Tee, fresh } from "./tee";
import {
	TermError,
	busy,
	foreground,
	openTerm,
	shownSeq,
	vtOf,
} from "./term";
import { predictTyped } from "./termFrame";
import {
	Io,
	act,
	annotate,
	autoscroll,
	cancelDialog,
	closeKey,
	closeWindow,
	compress,
	configure,
	confirmDialog,
	decorate,
	drain,
	drainOutput,
	dropped,
	fail,
	fit,
	focus,
	frame,
	key,
	keyReleased,
	move,
	open,
	pasted,
	press,
	release,
	relight,
	reseed,
	select,
	settleSize,
	shutdown,
	text,
	unannotate,
	undecorate,
	wheel,
	write,
} from "./terminalIo";

export struct Snapshot {
	bytes: Vec<uint8>;
	seq: int64;
}

export struct ProgramSnapshot {
	revision: uint64;
	turns: uint64;
	directoryRevision: uint64;
	reports: ProgramReport[];
	error: string;
}

function takenFrom(remote: RemotePty | null, io: Io | null): Vec<uint8> {
	if (remote === null) { return []; }
	let got = remote.takeTyped();
	io?.term.predictTyped(got);
	return move got;
}

function vtIn(io: Io | null): Vt | null {
	return io === null ? null : io.term.vtOf();
}

function snapshotOf(io: Io, native: boolean): Snapshot | null {
	const vt = io.term.vtOf();
	if (vt === null) { return null; }
	let got = native ? vt.nativeSnapshot() : vt.snapshot();
	if (!got.ok) { return null; }
	return { bytes: move got.value, seq: io.term.shownSeq() };
}

export actor Shell {
	private io: Io | null = null;
	private refused: TermError | null = null;
	private remote: RemotePty | null = null;
	private spawned: Spawned = new Spawned();
	private initialDirectory: string;

	constructor(
		spec: PtySpec,
		teed: boolean = false,
		seed: Seed | null = null,
		inHolder: boolean = false,
	) {
		this.initialDirectory = spec.cwd ?? cwd();
		const remote = inHolder
			? RemotePty.held()
			: seed === null
				? null
				: RemotePty.empty();
		const opened = openTerm(
			remote === null ? spec.openerOf(this.spawned) : remote.openerOf(),
		);
		if (opened.ok) {
			if (teed) { opened.value.tee = Tee.fresh(); }
			opened.value.seed = seed;
			this.io = Io.open(opened.value);
			this.remote = remote;
		} else {
			this.refused = opened.error;
		}
	}

	openError(): TermError | null { return this.refused; }
	configure(settings: Settings): void { this.io?.configure(settings); }
	fit(cols: int32, rows: int32, cellWidth: int32, cellHeight: int32): void {
		this.io?.fit(cols, rows, cellWidth, cellHeight);
	}
	settleSize(): void { this.io?.settleSize(); }
	drain(): void { this.io?.drain(); }
	key(k: KeyEvent, time: float64): void { this.io?.key(k, time); }
	keyReleased(k: KeyEvent): void { this.io?.keyReleased(k); }
	text(typed: string, time: float64): void { this.io?.text(typed, time); }
	focus(gained: boolean): void { this.io?.focus(gained); }
	press(button: MouseButton, h: Hit, time: float64): void {
		this.io?.press(button, h, time);
	}
	move(h: Hit, pressed: boolean): void { this.io?.move(h, pressed); }
	release(button: MouseButton, h: Hit): void { this.io?.release(button, h); }
	wheel(notches: float64, h: Hit): void { this.io?.wheel(notches, h); }
	autoscroll(): void { this.io?.autoscroll(); }
	act(action: Action, text: string): void { this.io?.act(action, text); }
	select(request: SelectRequest): void { this.io?.select(request); }
	openSides(open: BitSet<Direction>): void {
		const io = this.io;
		if (io !== null) { io.controls.openSides = open; }
	}
	closeKey(): void { this.io?.closeKey(); }
	closeWindow(): void { this.io?.closeWindow(); }
	confirmDialog(): void { this.io?.confirmDialog(); }
	cancelDialog(): void { this.io?.cancelDialog(); }
	pasted(clipboard: string): void { this.io?.pasted(clipboard); }
	dropped(paths: string[]): void { this.io?.dropped(paths); }
	decorate(d: Decoration): void { this.io?.decorate(d); }
	undecorate(id: int32): void { this.io?.undecorate(id); }
	annotate(a: Annotation): void { this.io?.annotate(a); }
	unannotate(id: int32): void { this.io?.unannotate(id); }
	write(bytes: Vec<uint8>): void { this.io?.write(bytes); }
	nativeId(): int32 { return this.spawned.id; }

	feed(first: uint64, last: uint64, bytes: Vec<uint8>): void {
		const remote = this.remote;
		const io = this.io;
		if (remote === null || io === null) { return; }
		if (!remote.feed(first, last, bytes)) {
			io.fail(Where.Output, TermError.OutputOutOfOrder);
		}
		io.term.decor.ahead.heardOutput();
	}

	exited(code: int32, signal: int32): void {
		this.remote?.exited(code, signal);
	}

	heldForeground(busy: boolean, group: int32): void {
		const remote = this.remote;
		if (remote === null) { return; }
		remote.busy = busy;
		remote.foreground = group > 0 ? argvOf(group) : [];
	}

	replies(): Vec<uint8> {
		const remote = this.remote;
		if (remote === null) { return []; }
		let got = remote.takeTyped();
		return move got;
	}

	predict(enabled: boolean, rttMs: float64): void {
		this.io?.term.decor.ahead.predict(enabled, rttMs);
	}
	hideTyping(unseen: boolean): void { this.io?.term.decor.ahead.hide(unseen); }

	reseed(seed: Seed): void {
		const remote = this.remote;
		const io = this.io;
		if (remote === null || io === null) { return; }
		remote.dropInbound();
		io.reseed(seed);
	}

	typed(): Vec<uint8> {
		let got = takenFrom(this.remote, this.io);
		return move got;
	}

	keyTyped(k: KeyEvent, time: float64): Vec<uint8> {
		this.io?.key(k, time);
		let got = takenFrom(this.remote, this.io);
		return move got;
	}

	textTyped(typed: string, time: float64): Vec<uint8> {
		this.io?.text(typed, time);
		let got = takenFrom(this.remote, this.io);
		return move got;
	}

	output(): Drained | null {
		const io = this.io;
		if (io === null) { return null; }
		let got = io.drainOutput();
		if (!got.more) { vtIn(io)?.effects.programs.endReplay(); }
		return move got;
	}

	title(): string | null {
		const vt = vtIn(this.io);
		if (vt === null) { return null; }
		const got = vt.title();
		return got.ok ? got.value : null;
	}

	screenText(): string | null {
		const vt = vtIn(this.io);
		if (vt === null) { return null; }
		const got = vt.screenText();
		return got.ok ? got.value : null;
	}

	snapshot(native: boolean = false): Snapshot | null {
		const io = this.io;
		if (io === null) { return null; }
		return snapshotOf(io, native);
	}

	frame(): IoFrame | null {
		const io = this.io;
		if (io === null) { return null; }
		let got = io.frame();
		return move got;
	}

	compress(): number | null {
		const io = this.io;
		if (io === null) { return null; }
		return io.compress();
	}

	relight(ink: CellInk | null): FrameRows {
		const io = this.io;
		if (io === null) { return FrameRows.none(); }
		let got = io.relight(ink);
		return move got;
	}

	busy(): boolean {
		const io = this.io;
		return io !== null && io.term.busy();
	}

	foreground(): string[] {
		const io = this.io;
		return io === null || !io.term.alive ? [] : [...io.term.foreground()];
	}

	startedIn(): string { return this.initialDirectory; }

	restorePrograms(
		records: ProgramReport[],
		turns: uint64,
		replaying: boolean,
	): void {
		const vt = vtIn(this.io);
		if (vt === null) { return; }
		if (replaying) {
			vt.effects.programs.replayOver(records, turns);
		} else {
			vt.effects.programs.restore(records, turns);
		}
	}

	programStatus(): ProgramSnapshot {
		const io = this.io;
		const vt = vtIn(io);
		if (vt === null) {
			return {
				revision: 0, turns: 0, directoryRevision: 0, reports: [], error: "",
			};
		}
		const programs = vt.effects.programs;
		if (io !== null && !io.term.alive) { programs.settle(); }
		return {
			revision: programs.revision,
			turns: programs.turns,
			directoryRevision: vt.effects.directoryRevision,
			reports: [...programs.records], error: programs.error,
		};
	}

	pwd(): string | null {
		const vt = vtIn(this.io);
		if (vt === null) { return null; }
		const got = vt.pwd();
		return got.ok && got.value != "" ? got.value : null;
	}

	shutdown(): boolean {
		const io = this.io;
		if (io === null) { return false; }
		io.shutdown();
		this.io = null;
		return true;
	}
}

export async function closed(shell: Shell): Promise<void> {
	await shell.shutdown();
	stop(shell.pid, ExitReason.Normal);
}

export async function localCwd(shell: Shell): Promise<string | null> {
	const uri = await shell.pwd();
	if (uri === null) { return null; }
	const parsed = fileUri(uri);
	if (!parsed.ok || !isLocalHost(parsed.value.host, hostname())) {
		return null;
	}
	return isDir(parsed.value.path) ? parsed.value.path : null;
}

export async function opened(shell: Shell): Promise<TermError | null> {
	return await shell.openError();
}
