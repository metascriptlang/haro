type Errno = int32;

when (windows) {
	import { freeWide, widePath } from "std/fs/widePath";

	@include("windows.h");
	@include("./crtIo.h");
	@include("fcntl.h");
	@include("sys/stat.h");

	extern struct Overlapped from "OVERLAPPED" { Offset: uint32; }
	extern const O_RDWR: int32 from "_O_RDWR";
	extern const O_CREAT: int32 from "_O_CREAT";
	extern const O_BINARY: int32 from "_O_BINARY";
	extern const O_NOINHERIT: int32 from "_O_NOINHERIT";
	extern const S_IREAD: int32 from "_S_IREAD";
	extern const S_IWRITE: int32 from "_S_IWRITE";
	extern const LOCKFILE_EXCLUSIVE_LOCK: uint32;
	extern const LOCKFILE_FAIL_IMMEDIATELY: uint32;
	extern const ERROR_LOCK_VIOLATION: uint32;
	extern const ERROR_IO_PENDING: uint32;

	extern function openWide(
		path: Ptr<uint16>,
		flags: int32,
		mode: int32,
	): int32 from "_wopen";
	extern function closeFd(fd: int32): int32 from "_close";
	extern function handleOf(fd: int32): int64 from "_get_osfhandle";
	extern function truncateFd(fd: int32, length: int32): int32 from "_chsize";
	extern function writeFd(
		fd: int32,
		data: cstring,
		count: uint32,
	): int32 from "_write";
	extern function LockFileEx(
		file: Ptr<void>,
		flags: uint32,
		reserved: uint32,
		low: uint32,
		high: uint32,
		at: Ptr<Overlapped>,
	): int32;
	extern function GetLastError(): uint32;

	// A lock on Windows keeps others from the bytes it covers, so it covers one
	// past any content: what the file says stays readable.
	const LOCKED_BYTE: uint32 = 0x7fffffff;

	export function openLockFile(path: string): int32 | null {
		const wide = widePath(path);
		if (wide === null) { return null; }
		const fd = openWide(
			wide,
			O_RDWR | O_CREAT | O_BINARY | O_NOINHERIT,
			S_IREAD | S_IWRITE,
		);
		freeWide(wide);
		return fd < 0 ? null : fd;
	}

	export function tryLock(fd: int32): Result<void, Errno> {
		let at: Overlapped = { Offset: LOCKED_BYTE };
		const locked = LockFileEx(
			handleOf(fd) as Ptr<void>,
			LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY,
			0,
			1,
			0,
			at as Ptr<Overlapped>,
		);
		return locked != 0 ? Result.ok(null) : Result.err(GetLastError() as Errno);
	}

	export function writeLockFile(fd: int32, text: string): void {
		const _cut = truncateFd(fd, 0);
		const _wrote = writeFd(fd, text, text.byteLength as uint32);
	}

	function heldElsewhere(e: Errno): boolean {
		return e == (ERROR_LOCK_VIOLATION as Errno) ||
			e == (ERROR_IO_PENDING as Errno);
	}
} else {
	@include("fcntl.h");
	@include("sys/file.h");
	@include("unistd.h");
	@include("errno.h");

	extern const O_RDWR: int32 from "O_RDWR";
	extern const O_CREAT: int32 from "O_CREAT";
	extern const O_CLOEXEC: int32 from "O_CLOEXEC";
	extern const LOCK_EX: int32 from "LOCK_EX";
	extern const LOCK_NB: int32 from "LOCK_NB";
	extern const EWOULDBLOCK: int32 from "EWOULDBLOCK";
	extern const EAGAIN: int32 from "EAGAIN";
	extern const EINTR: int32 from "EINTR";
	extern const errno: Errno from "errno";

	extern function openFd(
		path: cstring,
		flags: int32,
		mode: int32,
	): int32 from "open";
	extern function closeFd(fd: int32): int32 from "close";
	extern function flockFd(fd: int32, op: int32): int32 from "flock";
	extern function truncateFd(fd: int32, length: int64): int32 from "ftruncate";
	extern function writeFd(
		fd: int32,
		data: cstring,
		count: uint64,
	): int64 from "write";

	export function openLockFile(path: string): int32 | null {
		const fd = openFd(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600);
		return fd < 0 ? null : fd;
	}

	export function tryLock(fd: int32): Result<void, Errno> {
		if (flockFd(fd, LOCK_EX | LOCK_NB) == 0) { return Result.ok(null); }
		return Result.err(errno);
	}

	export function writeLockFile(fd: int32, text: string): void {
		const _cut = truncateFd(fd, 0);
		const _wrote = writeFd(fd, text, text.byteLength as uint64);
	}

	function heldElsewhere(e: Errno): boolean {
		return e == EWOULDBLOCK || e == EAGAIN || e == EINTR;
	}
}

export function closeLockFile(fd: int32): void {
	const _closed = closeFd(fd);
}

export async function lockWhenFree(
	fd: int32,
	pollMs: int32,
): Promise<Result<void, Errno>> {
	while (true) {
		const got = tryLock(fd);
		if (got.ok) { return Result.ok(null); }
		if (!heldElsewhere(got.error)) { return Result.err(got.error); }
		await sleepAsync(pollMs);
	}
}
