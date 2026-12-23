import { encodeHex } from "std/core/encoding";
import { randomOctets } from "std/crypto/pure/random";
import { mkdir, readDir, readFile, remove, removeAll, writeFile } from "std/fs";
import { basename, dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { startDetached } from "../process/detached";
import {
	closeLockFile,
	openLockFile,
	tryLock,
	writeLockFile,
} from "../process/fileLock";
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

function holderSockets(socket: string): string[] {
	const dir = dirname(socket);
	const prefix = basename(holderPrefix(socket));
	return readDir(dir)
		.filter((name: string): boolean => name.startsWith(prefix) && name.endsWith(".sock"))
		.sort()
		.map((name: string): string => join(dir, name));
}

export interface FoundHolders {
	links: HolderLink[];
	gone: string[];
}

// Every holder still running beside the socket, linked before the server serves, so the kept panes
// take their programs back; a socket whose holder is gone is removed.
export async function linkHolders(socket: string, say: (line: string) => void): Promise<FoundHolders> {
	const links: HolderLink[] = [];
	const gone: string[] = [];
	for (const path of holderSockets(socket)) {
		const conn = await connectToUnix(path, HOLDER_DIAL_MS);
		if (!conn.ok) {
			gone.push(path);
			const _removed = remove(path);
			continue;
		}
		const link = await HolderLink.open(conn.value, say, path);
		if (link.ok) {
			links.push(link.value);
		} else {
			say(`haro server: the holder at ${path} was not taken over: ${link.error}`);
		}
	}
	return { links, gone };
}

// Holders listen beside the server's socket, `haro.sock` -> `haro.holder.<8 hex>.sock`.
export function holderSocketPath(socket: string): string {
	const tag = randomOctets(HOLDER_ID_DIGITS / 2).encodeHex();
	return `${holderPrefix(socket)}${tag}.sock`;
}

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
	writeLockFile(fd, socket);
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
	const launched = startDetached([exe, "hold", "--socket", holder], log);
	if (!launched.ok) { return Result.err(`starting the holder failed: ${launched.error}`); }
	const deadline = Date.now() + HOLDER_START_MS;
	while (Date.now() < deadline) {
		const conn = await connectToUnix(holder, HOLDER_DIAL_MS);
		if (conn.ok) { return await HolderLink.open(conn.value, say, holder); }
		await sleepAsync(HOLDER_POLL_MS);
	}
	return Result.err(`the holder did not listen at ${holder} within ${HOLDER_START_MS / 1000} s; ${log} says why`);
}

test "the core lock is held while its server lives, and names the whole of a socket path that is not ASCII" {
	const lockPath = join(tmpDir(), `haro-core-${Date.now()}.lock`);
	const socket = "/tmp/đường dẫn/haro.sock";
	assert !coreLockHeld(lockPath);
	assert takeCoreLock(lockPath, socket) == CoreLock.Taken;
	assert coreLockHeld(lockPath);
	releaseCoreLock();
	assert !coreLockHeld(lockPath);
	const said = readFile(lockPath);
	const _removed = removeAll(lockPath);
	assert said.ok && said.value == socket, said.ok ? said.value : "";
}

test "a holder is found beside its server's socket however that path is spelled" {
	const run = join(tmpDir(), `haro-holders-${Date.now()}`);
	assert mkdir(run).ok;
	for (const name of ["haro.sock", "haro.holder.0a.sock", "haro.holder.0a.log", "other.holder.0b.sock"]) {
		assert writeFile(join(run, name), "").ok;
	}
	const doubled = `${dirname(run)}//${basename(run)}/haro.sock`;
	const found = [...holderSockets(join(run, "haro.sock")), ...holderSockets(doubled)];
	const _removed = removeAll(run);
	assert found.length == 2 && found.every((path: string): boolean => basename(path) == "haro.holder.0a.sock"), found.join(" ");
}
