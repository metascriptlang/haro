import {
	acceptAsync,
	bind,
	bindUnix,
	close as closeFd,
	connectUnix,
	createSocket,
	createUnixSocket,
	listen,
	setNonBlocking,
} from "std/net";
import { chmod, exists, isLinkLike, mkdir, remove } from "std/fs";
import { dirname } from "std/fs/path";
import { Connection } from "./connection";
import { closeInUse, widened } from "./sockets";

const BACKLOG: int32 = 64;
const OWNER_ONLY_DIR: int32 = 0o700;
const OWNER_ONLY_SOCKET: int32 = 0o600;

export enum ListenError {
	AlreadyRunning,
	UnsafeDir,
	BindFailed,
	ListenFailed,
}

export struct ListenHandlers {
	accepted: (c: Connection) => void;
	failed: () => void;
}

export class Listener {
	readonly fd: int32;
	readonly path: string | null;
	private handlers: ListenHandlers;
	private open: boolean = true;

	constructor(fd: int32, path: string | null, handlers: ListenHandlers) {
		this.fd = fd;
		this.path = path;
		this.handlers = handlers;
	}

	isOpen(): boolean { return this.open; }

	accepted(fd: int32): void {
		this.handlers.accepted(
			new Connection(this.path === null ? fd : widened(fd)),
		);
	}

	close(): void {
		if (!this.open) { return; }
		this.open = false;
		closeInUse(this.fd);
		const path = this.path;
		if (path !== null) { const _removed = remove(path); }
	}

	fail(): void {
		if (!this.open) { return; }
		const failed = this.handlers.failed;
		this.close();
		failed();
	}
}

async function acceptLoop(l: Listener): Promise<void> {
	while (l.isOpen()) {
		const fd = await acceptAsync(l.fd);
		if (!l.isOpen()) {
			if (fd >= 0) { closeFd(fd); }
			return;
		}
		if (fd < 0) {
			l.fail();
			return;
		}
		l.accepted(fd);
	}
}

function listening(
	fd: int32,
	path: string | null,
	handlers: ListenHandlers,
): Result<Listener, ListenError> {
	if (listen(fd, BACKLOG) != 0 || setNonBlocking(fd) != 0) {
		closeFd(fd);
		if (path !== null) { const _removed = remove(path); }
		return Result.err(ListenError.ListenFailed);
	}
	const l = new Listener(fd, path, handlers);
	const _accepting = acceptLoop(l);
	return Result.ok(l);
}

function privateDir(dir: string): boolean {
	if (!mkdir(dir).ok) { return false; }
	const link = isLinkLike(dir);
	return link.ok && !link.value && chmod(dir, OWNER_ONLY_DIR).ok;
}

function answers(path: string): boolean {
	const fd = createUnixSocket();
	if (fd < 0) { return false; }
	const _nonBlocking = setNonBlocking(fd);
	const reached = connectUnix(fd, path) == 0;
	closeFd(fd);
	return reached;
}

export function listenUnix(
	path: string,
	handlers: ListenHandlers,
): Result<Listener, ListenError> {
	if (!privateDir(dirname(path))) { return Result.err(ListenError.UnsafeDir); }
	if (exists(path)) {
		if (answers(path)) { return Result.err(ListenError.AlreadyRunning); }
		const _removed = remove(path);
	}
	const fd = createUnixSocket();
	if (fd < 0) { return Result.err(ListenError.BindFailed); }
	if (bindUnix(fd, path) != 0) {
		closeFd(fd);
		return Result.err(ListenError.BindFailed);
	}
	if (!chmod(path, OWNER_ONLY_SOCKET).ok) {
		closeFd(fd);
		const _removed = remove(path);
		return Result.err(ListenError.BindFailed);
	}
	return listening(fd, path, handlers);
}

export function listenTcp(
	address: string,
	port: int32,
	handlers: ListenHandlers,
): Result<Listener, ListenError> {
	const fd = createSocket();
	if (fd < 0) { return Result.err(ListenError.BindFailed); }
	if (bind(fd, address, port) != 0) {
		closeFd(fd);
		return Result.err(ListenError.BindFailed);
	}
	return listening(fd, null, handlers);
}
