import { Pty, PtyError } from "../pty/transport";
import { Seed, seededVt } from "../pty/remote";
import { Vt } from "../vt/vt";

export enum SessionError {
	PtyReadFailed,
	PtyWriteFailed,
	PtyBacklogged,
	VtCreateFailed,
	VtReadFailed,
	ResizeFailed,
}

export struct Session {
	pty: Pty;
	vt: Vt;
}

function screenOf(
	pty: Pty,
	seed: Seed | null,
	cols: int32,
	rows: int32,
	cellWidth: int32,
	cellHeight: int32,
): Result<Vt, SessionError> {
	const vt = seed === null ? Vt.create(cols, rows) : seed.seededVt();
	if (!vt.ok) { return Result.err(SessionError.VtCreateFailed); }
	const pullFailed = pty.ownsScreen && !vt.value.setPullScrollback(false).ok;
	if (pullFailed || !vt.value.resize(cols, rows, cellWidth, cellHeight).ok) {
		vt.value.free();
		return Result.err(SessionError.VtCreateFailed);
	}
	return Result.ok(vt.value);
}

export function start(
	this typeof Session,
	pty: Pty,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
	seed: Seed | null = null,
): Result<Session, SessionError> {
	const vt = screenOf(pty, seed, cols, rows, cellWidth, cellHeight);
	if (!vt.ok) {
		pty.close();
		return Result.err(vt.error);
	}
	return Result.ok({ pty: pty, vt: vt.value });
}

export function reseeded(
	this s: Session,
	seed: Seed,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<Session, SessionError> {
	const vt = try screenOf(s.pty, seed, cols, rows, cellWidth, cellHeight);
	vt.dropReplies();
	s.vt.free();
	return Result.ok({ pty: s.pty, vt: vt });
}

export function pump(this s: Session, ref buf: Vec<uint8>): Result<boolean, SessionError> {
	const read = try s.pumped(buf, buf.length);
	return Result.ok(read >= 0);
}

export function pumped(this s: Session, ref buf: Vec<uint8>, n: int32): Result<int32, SessionError> {
	const r = s.pty.read(buf, n);
	if (!r.ok) {
		if (r.error == PtyError.Closed) { return Result.ok(-1); }
		return Result.err(SessionError.PtyReadFailed);
	}
	if (r.value > 0) {
		s.vt.write(buf[0..r.value]);
		try s.answer();
	}
	return Result.ok(r.value);
}

export function answer(this s: Session): Result<void, SessionError> {
	if (s.pty.takesReplies) { return s.sendReplies(); }
	s.vt.dropReplies();
	return Result.ok(null);
}

export function sendReplies(this s: Session): Result<void, SessionError> {
	const replies = s.vt.pendingReplies();
	if (replies.length == 0) { return Result.ok(null); }
	try s.send(replies);
	s.vt.dropReplies();
	return Result.ok(null);
}

export function send(this s: Session, data: Readonly<Span<uint8>>): Result<void, SessionError> {
	const wrote = s.pty.write(data);
	if (wrote.ok || s.pty.exitCode() !== null) { return Result.ok(null); }
	if (wrote.error == PtyError.Backlogged) { return Result.err(SessionError.PtyBacklogged); }
	return Result.err(SessionError.PtyWriteFailed);
}

export function resize(
	this s: Session,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<void, SessionError> {
	try s.resizeScreen(cols, rows, cellWidth, cellHeight);
	return s.resizePty(cols, rows, cellWidth, cellHeight);
}

export function resizeScreen(
	this s: Session,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<void, SessionError> {
	const resizedVt = s.vt.resize(cols, rows, cellWidth, cellHeight);
	if (!resizedVt.ok) { return Result.err(SessionError.ResizeFailed); }
	return s.answer();
}

export function resizePty(
	this s: Session,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<void, SessionError> {
	const resizedPty = s.pty.resize(cols, rows, cellWidth, cellHeight);
	if (!resizedPty.ok && s.pty.exitCode() === null) {
		return Result.err(SessionError.ResizeFailed);
	}
	return Result.ok(null);
}

export function close(this s: Session): void {
	s.pty.close();
	s.vt.free();
}
