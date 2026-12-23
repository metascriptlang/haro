import { ensureDir, exists, removeAll } from "std/fs";
import { join } from "std/fs/path";
import {
	BIN_ENTRY,
	BIN_SUBDIR,
	BUNDLE_EXECUTABLE,
	BUNDLE_SUBPATH,
} from "../server/paths";
import {
	closeLockFile,
	lockWhenFree,
	openLockFile,
} from "../process/fileLock";
import { run } from "./serverProcess";

export {
	BIN_ENTRY,
	BIN_SUBDIR,
	BUNDLE_EXECUTABLE,
	BUNDLE_SUBPATH,
} from "../server/paths";

export const ACTIVE_SUBDIR = "active";
export const VERSIONS_SUBDIR = "versions";

export type ServerCheck = (stagedExe: string) => Promise<boolean>;

const LOCK_POLL_MS: int32 = 1;

async function underInstallLock(
	haroDir: string,
	install: () => Promise<Result<string, string>>,
): Promise<Result<string, string>> {
	if (!ensureDir(haroDir).ok) {
		return Result.err(`cannot create ${haroDir}`);
	}
	const lockPath = join(haroDir, "install.lock");
	const fd = openLockFile(lockPath);
	if (fd === null) { return Result.err(`cannot open ${lockPath}`); }
	try {
		const locked = await lockWhenFree(fd, LOCK_POLL_MS);
		if (!locked.ok) {
			return Result.err(
				`cannot acquire install lock at ${lockPath}: errno ${locked.error}`,
			);
		}
		return await install();
	} finally {
		closeLockFile(fd);
	}
}

function directoriesMade(haroDir: string, names: string[]): boolean {
	return names.every((name: string): boolean =>
		ensureDir(join(haroDir, name)).ok);
}

when (!windows) {
	import { remove, rename, symlink } from "std/fs";

	async function newSlot(haroDir: string): Promise<Result<string, string>> {
		const template = join(join(haroDir, VERSIONS_SUBDIR), "XXXXXXXXXX");
		const made = await run(["mktemp", "-d", template]);
		if (!made.ok || made.value.code != 0) {
			return Result.err("cannot create exclusive install slot");
		}
		const slot = made.value.out.trim();
		return slot == "" ? Result.err("mktemp returned empty path") :
			Result.ok(slot);
	}

	async function copied(
		tool: string,
		command: string[],
	): Promise<Result<void, string>> {
		const ran = await run(command);
		if (ran.ok && ran.value.code == 0) { return Result.ok(null); }
		return Result.err(`${tool} failed: ${ran.ok ? ran.value.err : ran.error}`);
	}

	function binEntry(haroDir: string): string {
		return join(join(haroDir, BIN_SUBDIR), BIN_ENTRY);
	}

	// Renaming a fresh link over the entry leaves no moment without one.
	function published(haroDir: string, slot: string, exe: string): boolean {
		const tag = slot.slice(slot.lastIndexOf("/") + 1);
		const link = join(join(haroDir, BIN_SUBDIR), `.tmp-${tag}`);
		if (symlink(exe, link).ok && rename(link, binEntry(haroDir)).ok) {
			return true;
		}
		const _removed = remove(link);
		return false;
	}
}

when (macos) {
	@include("fcntl.h");
	@include("stdio.h");

	extern const AT_FDCWD: int32 from "AT_FDCWD";

	const RENAME_SWAP_FLAG: uint32 = 2;

	extern function renameatxNp(
		fromFd: int32,
		fromPath: cstring,
		toFd: int32,
		toPath: cstring,
		flags: uint32,
	): int32 from "renameatx_np";

	function swapped(a: string, b: string): boolean {
		return renameatxNp(AT_FDCWD, a, AT_FDCWD, b, RENAME_SWAP_FLAG) == 0;
	}

	async function signedAsServer(bundle: string): Promise<boolean> {
		const v = await run([
			"/usr/bin/codesign", "--verify", "--strict",
			"-R", `=identifier "dev.haro.server"`,
			bundle,
		]);
		return v.ok && v.value.code == 0;
	}

	async function stagedBundle(
		source: string,
		staged: string,
		validate: ServerCheck,
	): Promise<Result<void, string>> {
		try await copied("ditto", ["/usr/bin/ditto", source, staged]);
		const exe = join(staged, BUNDLE_EXECUTABLE);
		if (!exists(exe)) {
			return Result.err(
				`staged bundle at ${staged} is missing its server executable`,
			);
		}
		if (!(await signedAsServer(staged))) {
			return Result.err(
				"staged bundle failed signature check: expected identifier dev.haro.server",
			);
		}
		if (!(await validate(exe))) {
			return Result.err("staged server failed executable validation");
		}
		return Result.ok(null);
	}

	function activated(
		staged: string,
		active: string,
		firstInstall: boolean,
	): Result<void, string> {
		if (firstInstall) {
			return rename(staged, active).ok ? Result.ok(null) :
				Result.err(`cannot activate first install at ${active}`);
		}
		return swapped(staged, active) ? Result.ok(null) :
			Result.err(`atomic swap failed for ${active}`);
	}

	async function installBundle(
		source: string,
		haroDir: string,
		validate: ServerCheck,
	): Promise<Result<string, string>> {
		const directories = [VERSIONS_SUBDIR, ACTIVE_SUBDIR, BIN_SUBDIR];
		if (!directoriesMade(haroDir, directories)) {
			return Result.err(
				`cannot set up install directories under ${haroDir}`,
			);
		}
		const slot = try await newSlot(haroDir);
		const staged = join(slot, BUNDLE_SUBPATH);
		const ready = await stagedBundle(source, staged, validate);
		if (!ready.ok) {
			const _slot = removeAll(slot);
			return Result.err(ready.error);
		}
		const active = join(join(haroDir, ACTIVE_SUBDIR), BUNDLE_SUBPATH);
		const firstInstall = !exists(active);
		const activation = activated(staged, active, firstInstall);
		if (!activation.ok) {
			const _slot = removeAll(slot);
			return Result.err(activation.error);
		}
		if (firstInstall) { const _slot = removeAll(slot); }

		const bin = binEntry(haroDir);
		if (published(haroDir, slot, join(active, BUNDLE_EXECUTABLE))) {
			return Result.ok(bin);
		}
		if (firstInstall) {
			const _active = removeAll(active);
		} else if (swapped(active, staged)) {
			const _slot = removeAll(slot);
		} else {
			return Result.err(
				`cannot publish ${bin}; swap rollback failed: prior image at ${staged}, new active at ${active}`,
			);
		}
		return Result.err(`cannot publish bin entry at ${bin}`);
	}

	export async function installMacosBundle(
		carried: string,
		haroDir: string,
		validate: ServerCheck,
	): Promise<Result<string, string>> {
		const source = join(carried, BUNDLE_SUBPATH);
		if (!exists(join(source, BUNDLE_EXECUTABLE))) {
			return Result.err(`no Haro Server.app at ${carried}`);
		}
		return await underInstallLock(haroDir,
			(): Promise<Result<string, string>> =>
				installBundle(source, haroDir, validate));
	}
} else {
	export async function installMacosBundle(
		_carried: string,
		_haroDir: string,
		_validate: ServerCheck,
	): Promise<Result<string, string>> {
		return Result.err("macOS bundle installer requires macOS");
	}
}

when (!windows && !macos) {
	import { chmod } from "std/fs";

	async function stagedServer(
		carried: string,
		slot: string,
		validate: ServerCheck,
	): Promise<Result<void, string>> {
		try await copied("cp", ["/bin/cp", "-a", `${carried}/.`, slot]);
		const exe = join(slot, BIN_ENTRY);
		if (!exists(exe)) {
			return Result.err(
				`staged binary at ${exe} is missing after copy`,
			);
		}
		if (!chmod(exe, 0o755).ok) {
			return Result.err(`cannot make ${exe} executable`);
		}
		if (!(await validate(exe))) {
			return Result.err("staged server failed executable validation");
		}
		return Result.ok(null);
	}

	async function installServer(
		carried: string,
		haroDir: string,
		validate: ServerCheck,
	): Promise<Result<string, string>> {
		if (!directoriesMade(haroDir, [VERSIONS_SUBDIR, BIN_SUBDIR])) {
			return Result.err(
				`cannot set up install directories under ${haroDir}`,
			);
		}
		const slot = try await newSlot(haroDir);
		const ready = await stagedServer(carried, slot, validate);
		if (!ready.ok) {
			const _slot = removeAll(slot);
			return Result.err(ready.error);
		}
		const bin = binEntry(haroDir);
		if (!published(haroDir, slot, join(slot, BIN_ENTRY))) {
			const _slot = removeAll(slot);
			return Result.err(`cannot publish bin entry at ${bin}`);
		}
		return Result.ok(bin);
	}

	export async function installPlainServer(
		carried: string,
		haroDir: string,
		validate: ServerCheck,
	): Promise<Result<string, string>> {
		if (!exists(join(carried, BIN_ENTRY))) {
			return Result.err(`no haro-server at ${carried}`);
		}
		return await underInstallLock(haroDir,
			(): Promise<Result<string, string>> =>
				installServer(carried, haroDir, validate));
	}
} else {
	export async function installPlainServer(
		_carried: string,
		_haroDir: string,
		_validate: ServerCheck,
	): Promise<Result<string, string>> {
		return Result.err("plain server installer requires Linux");
	}
}

when (windows) {
	import { encodeHex } from "std/core/encoding";
	import { randomOctets } from "std/crypto/pure/random";
	import { mkdirExclusive } from "std/fs";
	import { pointed } from "../process/junction";
	import { localEntry } from "../server/paths";

	const COPY_MS: int32 = 120000;
	const ROBOCOPY_FAILED: int32 = 8;

	async function stagedServer(
		carried: string,
		slot: string,
		validate: ServerCheck,
	): Promise<Result<void, string>> {
		const native = (path: string): string => path.replaceAll("/", "\\");
		const quiet = ["/E", "/NJH", "/NJS", "/NP", "/NFL", "/NDL"];
		const copy = ["robocopy", native(carried), native(slot), ...quiet];
		const ran = try await run(copy, COPY_MS);
		if (ran.code >= ROBOCOPY_FAILED) {
			return Result.err(`robocopy failed (${ran.code}): ${ran.out.trim()}`);
		}
		const exe = join(slot, localEntry());
		if (!exists(exe)) {
			return Result.err(`staged binary at ${exe} is missing after copy`);
		}
		if (!(await validate(exe))) {
			return Result.err("staged server failed executable validation");
		}
		return Result.ok(null);
	}

	// A running program's file cannot be replaced, so each version has its own
	// folder and `bin` is a junction that turns to the new one: a server still
	// running keeps the files it started from.
	async function installServer(
		carried: string,
		haroDir: string,
		validate: ServerCheck,
	): Promise<Result<string, string>> {
		if (!directoriesMade(haroDir, [VERSIONS_SUBDIR, BIN_SUBDIR])) {
			return Result.err(
				`cannot set up install directories under ${haroDir}`,
			);
		}
		const tag = randomOctets(8).encodeHex();
		const slot = join(join(haroDir, VERSIONS_SUBDIR), tag);
		if (!mkdirExclusive(slot).ok) {
			return Result.err(`cannot create install slot ${slot}`);
		}
		const bin = join(haroDir, BIN_SUBDIR);
		let ready = await stagedServer(carried, slot, validate);
		if (ready.ok) { ready = pointed(bin, slot); }
		if (!ready.ok) {
			const _slot = removeAll(slot);
			return Result.err(ready.error);
		}
		return Result.ok(join(bin, localEntry()));
	}

	export async function installWindowsServer(
		carried: string,
		haroDir: string,
		validate: ServerCheck,
	): Promise<Result<string, string>> {
		if (!exists(join(carried, localEntry()))) {
			return Result.err(`no ${localEntry()} at ${carried}`);
		}
		return await underInstallLock(haroDir,
			(): Promise<Result<string, string>> =>
				installServer(carried, haroDir, validate));
	}
}
