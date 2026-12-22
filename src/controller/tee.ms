import { copyInto } from "../pty/bytes";
import { Pty, PtyError } from "../pty/transport";
import { MAX_SCREEN_BYTES } from "../server/protocol";

export struct Output {
	seq: int64;
	bytes: Vec<uint8>;
	readAt: float64;
}

export interface Tee {
	next: int64;
	taken: Vec<Output>;
	pending: Vec<uint8>;
	pendingReadAt: float64;
}

export function fresh(this typeof Tee): Tee {
	return { next: 1, taken: [], pending: [], pendingReadAt: 0 };
}

function seal(this tee: Tee): void {
	if (tee.pending.length == 0) { return; }
	tee.taken.push({
		seq: tee.next,
		bytes: move tee.pending,
		readAt: tee.pendingReadAt,
	});
	tee.pending = [];
	tee.next += 1;
}

function keep(this tee: Tee, bytes: Readonly<Span<uint8>>): void {
	if (tee.pending.length + bytes.length > MAX_SCREEN_BYTES) { tee.seal(); }
	if (tee.pending.length == 0) { tee.pendingReadAt = performance.now(); }
	const at = tee.pending.length;
	tee.pending.length = at + bytes.length;
	copyInto(tee.pending, at, bytes);
}

export function teed(pty: Pty, tee: Tee): Pty {
	return {
		...pty,
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => {
			const got = pty.read(buf, n);
			if (got.ok && got.value > 0) { tee.keep(buf[0..got.value]); }
			return got;
		},
	};
}

export function lastSeq(this tee: Tee): int64 {
	return tee.pending.length == 0 ? tee.next - 1 : tee.next;
}

export function take(this tee: Tee): Vec<Output> {
	tee.seal();
	const taken = move tee.taken;
	tee.taken = [];
	return taken;
}
