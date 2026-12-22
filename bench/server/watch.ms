import { Feed } from "../../src/client/feeds";
import { Pty, PtyError } from "../../src/pty/transport";
import { Vt, cursor, lines, update } from "../../src/vt/vt";

const TAIL_BYTES: int32 = 64;

export class Watch {
	bytes: int64 = 0;
	pattern: Vec<uint8> = [];
	matched: int32 = 0;
	found: boolean = false;
	heldAt: float64 = -1;
	arrivedAt: float64 = -1;
	first: int64 = -1;
	last: int64 = -1;
}

export function expect(this w: Watch, pattern: Vec<uint8>): void {
	w.pattern = pattern;
	w.matched = 0;
	w.found = false;
	w.heldAt = -1;
	w.arrivedAt = -1;
	w.first = -1;
	w.last = -1;
}

export function arrived(this w: Watch, at: float64, f: Feed): void {
	if (w.found || w.arrivedAt >= 0 || w.pattern.length != 1) { return; }
	for (const b of f.bytes) {
		if (b == w.pattern[0]) {
			w.arrivedAt = at;
			w.first = f.first as int64;
			w.last = f.last as int64;
			return;
		}
	}
}

export function scan(this w: Watch, buf: Span<uint8>, n: int32): void {
	w.bytes += n as int64;
	if (w.found || w.pattern.length == 0) { return; }
	const from = Math.max(0, n - TAIL_BYTES);
	if (from > 0) { w.matched = 0; }
	for (let i = from; i < n; i++) {
		const b = buf[i];
		if (b == w.pattern[w.matched]) {
			w.matched += 1;
		} else {
			w.matched = b == w.pattern[0] ? 1 : 0;
		}
		if (w.matched == w.pattern.length) {
			w.found = true;
			return;
		}
	}
}

export function shownIn(
	this w: Watch,
	vt: Vt,
	arrivedAt: float64,
): Result<void, string> {
	if (w.found || w.pattern.length == 0) { return Result.ok(null); }
	const updated = vt.update();
	if (!updated.ok) { return Result.err(`update: ${updated.error.toString()}`); }
	const at = vt.cursor();
	const rows = vt.lines();
	if (!at.ok || !rows.ok) { return Result.err("the VT did not read back"); }
	const cursor = at.value;
	if (cursor === null) { return Result.ok(null); }
	const row = rows.value[cursor.y];
	const above = cursor.y > 0 ? rows.value[cursor.y - 1] : "";
	const pattern = w.pattern.asString();
	if (w.pattern.length == 1) {
		const before =
			cursor.x > 0 ? row.slice(cursor.x - 1, cursor.x) : above.slice(-1);
		const under = row.slice(cursor.x, cursor.x + 1);
		w.found = before == pattern || under == pattern;
	} else {
		const shown = pattern.trimEnd();
		w.found = row.includes(shown) || above.includes(shown);
	}
	w.matched = 0;
	if (w.found && w.arrivedAt < 0) { w.arrivedAt = arrivedAt; }
	w.settle();
	return Result.ok(null);
}

export function settle(this w: Watch): void {
	if (w.found && w.heldAt < 0) { w.heldAt = performance.now(); }
}

export function watched(pty: Pty, w: Watch): Pty {
	return {
		...pty,
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => {
			const got = pty.read(buf, n);
			if (got.ok && got.value > 0) { w.scan(buf, got.value); }
			return got;
		},
	};
}
