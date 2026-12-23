import { NativePty, busy, close, exitCode, exitSignal, foregroundGroup, foregroundName, read, readsUnseen, resize, wait, write } from "./pty";
import { ptyChildPid } from "./nativePty.h";
import { PtyError } from "./transport";

when (windows) {
	import { ptyTerminate } from "./nativePty.h";
} else {
	@include("signal.h");
	extern function kill(pid: int32, sig: int32): int32;
}

export const TAIL_BYTES: int32 = 1024 * 1024;
const READ_BYTES: int32 = 64 * 1024;

export struct PtyExitStatus {
	code: int32 | null;
	signal: int32 | null;
}

// Where a held terminal's output goes while a server is attached: behind() says the server has fallen far
// enough back that its programs should wait, as a PTY nobody reads would.
export interface OutputSink {
	behind: () => boolean;
	output: (bytes: uint8[]) => void;
}

// The newest bytes of a terminal, at most TAIL_BYTES of them, so a server that starts after a crash can
// rebuild the screen.
export class TailRing {
	private bytes: uint8[];
	private start: int32 = 0;
	private size: int32 = 0;

	constructor(capacity: int32) {
		this.bytes = new Array(capacity);
	}

	length(): int32 { return this.size; }
	room(): int32 { return this.bytes.length - this.size; }
	clear(): void {
		this.start = 0;
		this.size = 0;
	}

	push(data: Readonly<Span<uint8>>): void {
		const capacity = this.bytes.length;
		for (let i = 0; i < data.length; i++) {
			if (this.size == capacity) {
				this.start = (this.start + 1) % capacity;
				this.size--;
			}
			this.bytes[(this.start + this.size) % capacity] = data[i];
			this.size++;
		}
	}

	contents(): uint8[] {
		const out: uint8[] = new Array(this.size);
		const capacity = this.bytes.length;
		for (let i = 0; i < this.size; i++) { out[i] = this.bytes[(this.start + i) % capacity]; }
		return out;
	}
}

export function childPid(this p: NativePty): uint32 {
	return ptyChildPid(p.id) as uint32;
}

// One terminal a holder keeps for whichever server is attached. It always reads, so programs never stall on
// a full PTY, except while the attached server falls behind, or after a planned handover's cutoff while no
// server has taken over: then every byte is kept for the next one, and programs wait once the tail is full.
export class HeldPty {
	readonly native: NativePty;
	readonly id: uint32;
	private _pid: uint32;
	private _cols: int32;
	private _rows: int32;
	private _exit: PtyExitStatus | null = null;
	private _drained: boolean = false;
	private ring: TailRing = new TailRing(TAIL_BYTES);
	private keepAll: boolean = false;
	private buf: uint8[] = new Array(READ_BYTES);

	constructor(native: NativePty, id: uint32, pid: uint32, cols: int32, rows: int32) {
		this.native = native;
		this.id = id;
		this._pid = pid;
		this._cols = cols;
		this._rows = rows;
	}

	pid(): uint32 { return this._pid; }
	cols(): int32 { return this._cols; }
	rows(): int32 { return this._rows; }
	exit(): PtyExitStatus | null { return this._exit; }
	drained(): boolean { return this._drained; }
	tail(): uint8[] { return this.ring.contents(); }

	// A planned handover: the leaving server saved this screen up to here, so the next one replays only
	// what follows, and none of it may be dropped.
	cutoff(): void {
		this.ring.clear();
		this.keepAll = true;
	}

	// A server attached and receives the output from here on.
	adopted(): void { this.keepAll = false; }

	resize(cols: int32, rows: int32, cellWidth: int32 = 0, cellHeight: int32 = 0): Result<void, PtyError> {
		if (cols <= 0 || rows <= 0 || cellWidth < 0 || cellHeight < 0) {
			return Result.err(PtyError.ResizeFailed);
		}
		const r = this.native.resize(cols, rows, cellWidth, cellHeight);
		if (!r.ok) { return r; }
		this._cols = cols;
		this._rows = rows;
		return Result.ok(null);
	}

	write(data: Readonly<Span<uint8>>): Result<void, PtyError> {
		return this.native.write(data);
	}

	// The foreground job, or the program itself when the terminal has none.
	// Windows has no signal to ask a program with: any ends the pane's job.
	signal(sig: int32): void {
		if (this._drained) { return; }
		when (windows) {
			ptyTerminate(this.native.id);
		} else {
			const own = ptyChildPid(this.native.id);
			const group = this.native.foregroundGroup();
			const target: int32 = group > 0 ? group : own;
			if (target <= 0) { return; }
			const _sent = kill(-target, sig);
		}
	}

	busy(): boolean { return this.native.busy(); }
	foreground(): string { return this.native.foregroundName(this.native.foregroundGroup()); }
	unseen(): boolean { return this.native.readsUnseen(); }

	// Reads what the terminal has written so far into the tail and to `sink`; returns whether it read any.
	pump(sink: OutputSink | null): boolean {
		let any = false;
		while (!this._drained) {
			if (sink !== null && sink.behind()) { return any; }
			const keep = this.keepAll && sink === null;
			const room = keep ? this.ring.room() : READ_BYTES;
			if (room == 0) { return any; }
			const ready = this.native.wait(0);
			if (!ready.ok) {
				this.ended();
				return any;
			}
			if (!ready.value) { return any; }
			const got = this.native.read(this.buf[0..(room < READ_BYTES ? room : READ_BYTES)]);
			if (!got.ok) {
				if (got.error == PtyError.Closed) { this.ended(); }
				return any;
			}
			const n = got.value;
			if (n == 0) { return any; }
			any = true;
			this.ring.push(this.buf[0..n]);
			if (sink !== null) { sink.output(this.buf[0..n].slice()); }
		}
		return any;
	}

	close(): void { this.native.close(); }

	private ended(): void {
		if (this._drained) { return; }
		this._exit = { code: this.native.exitCode(), signal: this.native.exitSignal() };
		this._drained = true;
	}
}
