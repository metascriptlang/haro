type Errno = int32;

when (!windows) {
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

	export function openLockFile(path: string): int32 | null {
		const fd = openFd(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600);
		return fd < 0 ? null : fd;
	}

	export function closeLockFile(fd: int32): void {
		const _closed = closeFd(fd);
	}

	export function tryLock(fd: int32): Result<void, Errno> {
		if (flockFd(fd, LOCK_EX | LOCK_NB) == 0) { return Result.ok(null); }
		return Result.err(errno);
	}

	export async function lockWhenFree(
		fd: int32,
		pollMs: int32,
	): Promise<Result<void, Errno>> {
		while (true) {
			const got = tryLock(fd);
			if (got.ok) { return Result.ok(null); }
			const e = got.error;
			if (e != EWOULDBLOCK && e != EAGAIN && e != EINTR) {
				return Result.err(e);
			}
			await sleepAsync(pollMs);
		}
	}
}
