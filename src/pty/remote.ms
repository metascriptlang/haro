import { Pty, PtyError } from "./transport";
import { append, copyInto } from "./bytes";
import { Vt, VtError, create, restore, write } from "../vt/vt";

export struct Seed {
	native: boolean;
	cols: int32;
	rows: int32;
	bytes: Vec<uint8>;
}

export function seededVt(this seed: Seed): Result<Vt, VtError> {
	if (seed.bytes.length == 0) { return Vt.create(seed.cols, seed.rows); }
	if (seed.native) { return Vt.restore(seed.bytes); }
	const vt = try Vt.create(seed.cols, seed.rows);
	vt.write(seed.bytes);
	return Result.ok(vt);
}

// A terminal whose program runs elsewhere. A held one runs in this server's holder: its screen is the
// program's own, so this side answers the program's queries and reports its exit and foreground job.
export interface RemotePty {
	inbound: Vec<Vec<uint8>>;
	head: int32;
	typed: Vec<uint8>;
	lastSeq: uint64;
	closed: boolean;
	held: boolean;
	exitCode: int32 | null;
	exitSignal: int32;
	busy: boolean;
	foreground: string[];
}

export function empty(this typeof RemotePty): RemotePty {
	return {
		inbound: [], head: 0, typed: [], lastSeq: 0, closed: false,
		held: false, exitCode: null, exitSignal: 0, busy: true, foreground: [],
	};
}

export function held(this typeof RemotePty): RemotePty {
	return { ...RemotePty.empty(), held: true, busy: false };
}

export function exited(this r: RemotePty, code: int32, signal: int32): void {
	r.exitCode = code;
	r.exitSignal = signal;
}

export function feed(this r: RemotePty, first: uint64, last: uint64, sink bytes: Vec<uint8>): boolean {
	if (first <= r.lastSeq) { return false; }
	r.lastSeq = last;
	if (bytes.length > 0) { r.inbound.push(bytes); }
	return true;
}

export function dropInbound(this r: RemotePty): void {
	r.inbound = [];
	r.head = 0;
}

export function takeTyped(this r: RemotePty): Vec<uint8> {
	const typed = r.typed;
	r.typed = [];
	return typed;
}

function read(this r: RemotePty, ref buf: Vec<uint8>, limit: int32): int32 {
	let n: int32 = 0;
	while (n < limit && r.inbound.length > 0) {
		const chunk: Readonly<Span<uint8>> = r.inbound[0];
		const take = Math.min(chunk.length - r.head, limit - n);
		copyInto(buf, n, chunk[r.head..r.head + take]);
		const ended = r.head + take == chunk.length;
		n += take;
		r.head += take;
		if (ended) {
			r.inbound.shift();
			r.head = 0;
		}
	}
	return n;
}

export function asPty(this r: RemotePty): Pty {
	return {
		wait: (timeoutMs: int32): Result<boolean, PtyError> => {
			return Result.ok(r.inbound.length > 0 || r.exitCode !== null);
		},
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => {
			if (r.closed || (r.inbound.length == 0 && r.exitCode !== null)) { return Result.err(PtyError.Closed); }
			return Result.ok(r.read(buf, n));
		},
		write: (data: Readonly<Span<uint8>>): Result<void, PtyError> => {
			if (r.closed) { return Result.err(PtyError.Closed); }
			r.typed.append(data);
			return Result.ok(null);
		},
		resize: (
			cols: int32,
			rows: int32,
			cellWidth: int32,
			cellHeight: int32,
		): Result<void, PtyError> => {
			return Result.ok(null);
		},
		exitCode: (): int32 | null => { return r.exitCode; },
		exitSignal: (): int32 => { return r.exitSignal; },
		close: (): void => { r.closed = true; },
		busy: (): boolean => { return r.busy; },
		foreground: (): string[] => { return r.foreground; },
		ownsScreen: r.held,
		takesReplies: r.held,
	};
}
