import { encodeHex } from "std/core/encoding";
import { randomOctets } from "std/crypto/pure/random";
import { readDir, remove } from "std/fs";
import { dirname, join } from "std/fs/path";
import { spawn as spawnProcess } from "std/process";
import { HOLDER_DIAL_MS, HolderLink, open } from "./holderLink";
import { connectToUnix } from "./transport";

export const HOLDER_START_MS: int32 = 10000;
const HOLDER_POLL_MS: int32 = 50;

export enum CoreLock { Taken, Held, Failed }

const HOLDER_ID_DIGITS: int32 = 8;
const MAX_SOCKET_PATH: int32 = 103;

// Refused before the server serves, so no pane meets it later.
export function holderSocketRefusal(socket: string): string | null {
	const longest = holderSocketPath(socket);
	if (longest.length <= MAX_SOCKET_PATH) { return null; }
	return `the holder's socket ${longest} is longer than the ${MAX_SOCKET_PATH} bytes a socket path may have; choose a shorter HARO_SOCKET`;
}

function holderPrefix(socket: string): string {
	const base = socket.endsWith(".sock") ? socket.slice(0, socket.length - 5) : socket;
	return `${base}.holder.`;
}

// Every holder still running beside the socket, linked before the server serves, so the kept panes
// take their programs back; a socket whose holder is gone is removed.
export async function linkHolders(socket: string, say: (line: string) => void): Promise<HolderLink[]> {
	const prefix = holderPrefix(socket);
	const dir = dirname(socket);
	const sockets = readDir(dir).map((name: string): string => join(dir, name))
		.filter((path: string): boolean => path.startsWith(prefix) && path.endsWith(".sock"));
	sockets.sort();
	const links: HolderLink[] = [];
	for (const path of sockets) {
		const conn = await connectToUnix(path, HOLDER_DIAL_MS);
		if (!conn.ok) {
			const _gone = remove(path);
			continue;
		}
		const link = await HolderLink.open(conn.value, say, path);
		if (link.ok) {
			links.push(link.value);
		} else {
			say(`haro server: the holder at ${path} was not taken over: ${link.error}`);
		}
	}
	return links;
}

// Holders listen beside the server's socket, `haro.sock` -> `haro.holder.<8 hex>.sock`.
export function holderSocketPath(socket: string): string {
	const tag = randomOctets(HOLDER_ID_DIGITS / 2).encodeHex();
	return `${holderPrefix(socket)}${tag}.sock`;
}

when (!windows) {
	import {
		closeLockFile,
		openLockFile,
		tryLock,
	} from "../process/fileLock";

	@include("unistd.h");

	extern function ftruncateFd(
		fd: int32,
		length: int64,
	): int32 from "ftruncate";
	extern function writeFd(
		fd: int32,
		data: cstring,
		count: uint64,
	): int64 from "write";

	class LockFd { fd: int32 | null = null; }

	const held = new LockFd();

	// One core per server instance: the lock lives as long as this process, so a core killed with -9
	// frees it. It names the socket the core serves.
	export function takeCoreLock(lockPath: string, socket: string): CoreLock {
		if (held.fd !== null) { return CoreLock.Taken; }
		const fd = openLockFile(lockPath);
		if (fd === null) { return CoreLock.Failed; }
		if (!tryLock(fd).ok) {
			closeLockFile(fd);
			return CoreLock.Held;
		}
		held.fd = fd;
		const _cut = ftruncateFd(fd, 0);
		const _named = writeFd(fd, socket, socket.byteLength as uint64);
		return CoreLock.Taken;
	}

	export function coreLockHeld(lockPath: string): boolean {
		const fd = openLockFile(lockPath);
		if (fd === null) { return false; }
		const free = tryLock(fd).ok;
		closeLockFile(fd);
		return !free;
	}

	export function releaseCoreLock(): void {
		const fd = held.fd;
		if (fd === null) { return; }
		closeLockFile(fd);
		held.fd = null;
	}
}

// Starts `<exe> hold --socket <holder>` in its own session, logging to `log`, and links to it once
// it listens.
export async function launchHolder(
	exe: string,
	socket: string,
	log: string,
	say: (line: string) => void,
): Promise<Result<HolderLink, string>> {
	const holder = holderSocketPath(socket);
	const refused = holderSocketRefusal(socket);
	if (refused !== null) { return Result.err(refused); }
	const detach = 'log=$1; shift; "$@" </dev/null >>"$log" 2>&1 &';
	const launched = spawnProcess("/bin/sh", ["-c", detach, "haro-hold", log, exe, "hold", "--socket", holder]);
	if (!launched.ok) { return Result.err(`starting the holder failed: ${launched.error.message}`); }
	const sh = launched.value;
	const _waited = sh.wait(HOLDER_START_MS);
	sh.close();
	const deadline = Date.now() + HOLDER_START_MS;
	while (Date.now() < deadline) {
		const conn = await connectToUnix(holder, HOLDER_DIAL_MS);
		if (conn.ok) { return await HolderLink.open(conn.value, say, holder); }
		await sleepAsync(HOLDER_POLL_MS);
	}
	return Result.err(`the holder did not listen at ${holder} within ${HOLDER_START_MS / 1000} s; ${log} says why`);
}

when (!windows) {
	import { readFile, removeAll } from "std/fs";
	import { tmpDir } from "std/os";

	test "the core lock is held while its server lives, and names the whole of a socket path that is not ASCII" {
		const lockPath = join(tmpDir(), `haro-core-${Date.now()}.lock`);
		const socket = "/tmp/đường dẫn/haro.sock";
		assert !coreLockHeld(lockPath);
		assert takeCoreLock(lockPath, socket) == CoreLock.Taken;
		assert coreLockHeld(lockPath);
		releaseCoreLock();
		assert !coreLockHeld(lockPath);
		const named = readFile(lockPath);
		const _removed = removeAll(lockPath);
		assert named.ok && named.value == socket, named.ok ? named.value : "";
	}
}
