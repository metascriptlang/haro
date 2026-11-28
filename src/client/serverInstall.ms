import { chmod, ensureDir, exists, remove, removeAll, rename, symlink } from "std/fs";
import { join } from "std/fs/path";
import { BIN_ENTRY, BIN_SUBDIR } from "../server/paths";
import { run } from "./serverProcess";

export { BIN_ENTRY, BIN_SUBDIR } from "../server/paths";

export const BUNDLE_SUBPATH = "Haro Server.app";
export const BUNDLE_EXECUTABLE = "Contents/MacOS/haro-server";
export const ACTIVE_SUBDIR = "active";
export const VERSIONS_SUBDIR = "versions";

when (macos) {
	@include("fcntl.h");
	@include("sys/file.h");
	@include("unistd.h");
	@include("errno.h");
	@include("stdio.h");

	extern const AT_FDCWD: int32 from "AT_FDCWD";
	extern const O_RDWR: int32 from "O_RDWR";
	extern const O_CREAT: int32 from "O_CREAT";
	extern const O_CLOEXEC: int32 from "O_CLOEXEC";
	extern const LOCK_EX: int32 from "LOCK_EX";
	extern const LOCK_NB: int32 from "LOCK_NB";
	extern const EWOULDBLOCK: int32 from "EWOULDBLOCK";
	extern const EAGAIN: int32 from "EAGAIN";
	extern const EINTR: int32 from "EINTR";
	extern const errno: int32 from "errno";

	const RENAME_SWAP_FLAG: uint32 = 2;

	extern function openFd(path: cstring, flags: int32, mode: int32): int32 from "open";
	extern function closeFd(fd: int32): int32 from "close";
	extern function flockFd(fd: int32, op: int32): int32 from "flock";
	extern function renameatxNp(fromFd: int32, fromPath: cstring, toFd: int32, toPath: cstring, flags: uint32): int32 from "renameatx_np";

	export async function installMacosBundle(
		carried: string,
		haroDir: string,
		validate: (stagedExe: string) => Promise<boolean>,
	): Promise<Result<string, string>> {
		const sourceBundle = join(carried, BUNDLE_SUBPATH);
		if (!exists(join(sourceBundle, BUNDLE_EXECUTABLE))) {
			return Result.err(`no Haro Server.app at ${carried}`);
		}

		if (!ensureDir(haroDir).ok) { return Result.err(`cannot create ${haroDir}`); }

		const lockPath = join(haroDir, "install.lock");
		const fd = openFd(lockPath, O_RDWR | O_CREAT | O_CLOEXEC, 0o600);
		if (fd < 0) { return Result.err(`cannot open ${lockPath}`); }
		try {
			while (true) {
				if (flockFd(fd, LOCK_EX | LOCK_NB) == 0) { break; }
				const e = errno;
				if (e != EWOULDBLOCK && e != EAGAIN && e != EINTR) {
					return Result.err(`cannot acquire install lock at ${lockPath}: errno ${e}`);
				}
				await sleepAsync(1);
			}
			return await installLocked(sourceBundle, haroDir, validate);
		} finally {
			const _c = closeFd(fd);
		}
	}

	async function verifyBundleSignature(stagedBundle: string): Promise<string | null> {
		const v = await run([
			"/usr/bin/codesign", "--verify", "--strict",
			"-R", `=identifier "dev.haro.server"`,
			stagedBundle,
		]);
		return v.ok && v.value.code == 0 ? null : `staged bundle failed signature check: expected identifier dev.haro.server`;
	}

	async function installLocked(
		sourceBundle: string,
		haroDir: string,
		validate: (stagedExe: string) => Promise<boolean>,
	): Promise<Result<string, string>> {
		const versionsDir = join(haroDir, VERSIONS_SUBDIR);
		const activeDir = join(haroDir, ACTIVE_SUBDIR);
		const activeBundlePath = join(activeDir, BUNDLE_SUBPATH);
		const activeExe = join(activeBundlePath, BUNDLE_EXECUTABLE);
		const binDir = join(haroDir, BIN_SUBDIR);
		const binPath = join(binDir, BIN_ENTRY);

		if (!ensureDir(versionsDir).ok || !ensureDir(activeDir).ok || !ensureDir(binDir).ok) {
			return Result.err(`cannot set up install directories under ${haroDir}`);
		}

		const mkt = await run(["mktemp", "-d", join(versionsDir, "XXXXXXXXXX")]);
		if (!mkt.ok || mkt.value.code != 0) { return Result.err(`cannot create exclusive install slot`); }
		const slotDir = mkt.value.out.trim();
		if (slotDir == "") { return Result.err(`mktemp returned empty path`); }

		const stagedBundle = join(slotDir, BUNDLE_SUBPATH);

		const copied = await run(["/usr/bin/ditto", sourceBundle, stagedBundle]);
		if (!copied.ok || copied.value.code != 0) {
			const _rm = removeAll(slotDir);
			const why = copied.ok ? copied.value.err : copied.error;
			return Result.err(`ditto failed: ${why}`);
		}

		if (!exists(join(stagedBundle, BUNDLE_EXECUTABLE))) {
			const _rm = removeAll(slotDir);
			return Result.err(`staged bundle at ${stagedBundle} is missing its server executable`);
		}

		const sigErr = await verifyBundleSignature(stagedBundle);
		if (sigErr !== null) {
			const _rm = removeAll(slotDir);
			return Result.err(sigErr);
		}

		if (!(await validate(join(stagedBundle, BUNDLE_EXECUTABLE)))) {
			const _rm = removeAll(slotDir);
			return Result.err(`staged server failed executable validation`);
		}

		const firstInstall = !exists(activeBundlePath);
		if (firstInstall) {
			if (!rename(stagedBundle, activeBundlePath).ok) {
				const _rm = removeAll(slotDir);
				return Result.err(`cannot activate first install at ${activeBundlePath}`);
			}
			const _rm = removeAll(slotDir);
		} else {
			if (renameatxNp(AT_FDCWD, stagedBundle, AT_FDCWD, activeBundlePath, RENAME_SWAP_FLAG) != 0) {
				const _rm = removeAll(slotDir);
				return Result.err(`atomic swap failed for ${activeBundlePath}`);
			}
		}

		const tmpLink = join(binDir, `.tmp-${slotDir.slice(slotDir.lastIndexOf("/") + 1)}`);
		const linked = symlink(activeExe, tmpLink).ok && rename(tmpLink, binPath).ok;
		if (!linked) {
			const _rm = remove(tmpLink);
			if (!firstInstall) {
				const rollback = renameatxNp(AT_FDCWD, activeBundlePath, AT_FDCWD, join(slotDir, BUNDLE_SUBPATH), RENAME_SWAP_FLAG);
				if (rollback == 0) {
					const _rm2 = removeAll(slotDir);
				} else {
					return Result.err(
						`cannot publish ${binPath}; swap rollback failed: prior image at ${join(slotDir, BUNDLE_SUBPATH)}, new active at ${activeBundlePath}`,
					);
				}
			} else {
				const _rm2 = removeAll(activeBundlePath);
			}
			return Result.err(`cannot publish bin entry at ${binPath}`);
		}

		return Result.ok(binPath);
	}
} else when (!macos) {
	export async function installMacosBundle(
		_carried: string,
		_haroDir: string,
		_validate: (stagedExe: string) => Promise<boolean>,
	): Promise<Result<string, string>> {
		return Result.err("macOS bundle installer requires macOS");
	}
}

when (!windows && !macos) {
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
	extern const errno: int32 from "errno";

	extern function openFd(path: cstring, flags: int32, mode: int32): int32 from "open";
	extern function closeFd(fd: int32): int32 from "close";
	extern function flockFd(fd: int32, op: int32): int32 from "flock";

	export async function installPlainServer(
		carried: string,
		haroDir: string,
		validate: (stagedExe: string) => Promise<boolean>,
	): Promise<Result<string, string>> {
		const sourceExe = join(carried, "haro-server");
		if (!exists(sourceExe)) {
			return Result.err(`no haro-server at ${carried}`);
		}

		if (!ensureDir(haroDir).ok) { return Result.err(`cannot create ${haroDir}`); }

		const lockPath = join(haroDir, "install.lock");
		const fd = openFd(lockPath, O_RDWR | O_CREAT | O_CLOEXEC, 0o600);
		if (fd < 0) { return Result.err(`cannot open ${lockPath}`); }
		try {
			while (true) {
				if (flockFd(fd, LOCK_EX | LOCK_NB) == 0) { break; }
				const e = errno;
				if (e != EWOULDBLOCK && e != EAGAIN && e != EINTR) {
					return Result.err(`cannot acquire install lock at ${lockPath}: errno ${e}`);
				}
				await sleepAsync(1);
			}
			return await installPlainLocked(carried, haroDir, validate);
		} finally {
			const _c = closeFd(fd);
		}
	}

	async function installPlainLocked(
		carried: string,
		haroDir: string,
		validate: (stagedExe: string) => Promise<boolean>,
	): Promise<Result<string, string>> {
		const versionsDir = join(haroDir, VERSIONS_SUBDIR);
		const binDir = join(haroDir, BIN_SUBDIR);
		const binPath = join(binDir, BIN_ENTRY);

		if (!ensureDir(versionsDir).ok || !ensureDir(binDir).ok) {
			return Result.err(`cannot set up install directories under ${haroDir}`);
		}

		const mkt = await run(["mktemp", "-d", join(versionsDir, "XXXXXXXXXX")]);
		if (!mkt.ok || mkt.value.code != 0) { return Result.err(`cannot create exclusive install slot`); }
		const slotDir = mkt.value.out.trim();
		if (slotDir == "") { return Result.err(`mktemp returned empty path`); }

		const stagedExe = join(slotDir, "haro-server");

		const copied = await run(["/bin/cp", "-a", `${carried}/.`, slotDir]);
		if (!copied.ok || copied.value.code != 0) {
			const _rm = removeAll(slotDir);
			const why = copied.ok ? copied.value.err : copied.error;
			return Result.err(`cp failed: ${why}`);
		}

		if (!exists(stagedExe)) {
			const _rm = removeAll(slotDir);
			return Result.err(`staged binary at ${stagedExe} is missing after copy`);
		}

		if (!chmod(stagedExe, 0o755).ok) {
			const _rm = removeAll(slotDir);
			return Result.err(`cannot make ${stagedExe} executable`);
		}

		if (!(await validate(stagedExe))) {
			const _rm = removeAll(slotDir);
			return Result.err(`staged server failed executable validation`);
		}

		const tmpLink = join(binDir, `.tmp-${slotDir.slice(slotDir.lastIndexOf("/") + 1)}`);
		const linked = symlink(stagedExe, tmpLink).ok && rename(tmpLink, binPath).ok;
		if (!linked) {
			const _rm = remove(tmpLink);
			const _rm2 = removeAll(slotDir);
			return Result.err(`cannot publish bin entry at ${binPath}`);
		}

		return Result.ok(binPath);
	}
}

when (windows || macos) {
	export async function installPlainServer(
		_carried: string,
		_haroDir: string,
		_validate: (stagedExe: string) => Promise<boolean>,
	): Promise<Result<string, string>> {
		return Result.err("plain server installer requires Linux");
	}
}
