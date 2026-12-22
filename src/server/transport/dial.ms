import {
	close as closeFd,
	connect,
	connectUnix,
	createSocket,
	createUnixSocket,
} from "std/net";
import { Connection } from "./connection";
import { widened } from "./sockets";

const TIMED_OUT: int32 = -2;

export enum ConnectError {
	Failed,
	TimedOut,
}

function dialedUnix(path: string): int32 {
	const fd = createUnixSocket();
	if (fd < 0) { return -1; }
	if (connectUnix(fd, path) == 0) { return widened(fd); }
	closeFd(fd);
	return -1;
}

function dialedTcp(host: string, port: int32): int32 {
	const fd = createSocket();
	if (fd < 0) { return -1; }
	if (connect(fd, host, port) == 0) { return fd; }
	closeFd(fd);
	return -1;
}

function closeWhenDialed(job: Promise<int32>): void {
	job.then((fd: int32): void => {
		if (fd >= 0) { closeFd(fd); }
	});
}

async function dialed(
	job: Promise<int32>,
	timeoutMs: int32,
): Promise<Result<Connection, ConnectError>> {
	let timer: number = 0;
	const expired = new Promise<int32>((resolve) => {
		timer = setTimeout((): void => { resolve(TIMED_OUT); }, timeoutMs);
	});
	const fd = await Promise.race([job, expired]);
	if (fd == TIMED_OUT) {
		closeWhenDialed(job);
		return Result.err(ConnectError.TimedOut);
	}
	clearTimeout(timer);
	if (fd < 0) { return Result.err(ConnectError.Failed); }
	return Result.ok(new Connection(fd));
}

export async function connectToUnix(
	path: string,
	timeoutMs: int32,
): Promise<Result<Connection, ConnectError>> {
	const target = path;
	const job = spawn((): int32 => dialedUnix(target), { move: [target] });
	return await dialed(job, timeoutMs);
}

export async function connectToTcp(
	host: string,
	port: int32,
	timeoutMs: int32,
): Promise<Result<Connection, ConnectError>> {
	const target = host;
	const job = spawn((): int32 => dialedTcp(target, port), { move: [target] });
	return await dialed(job, timeoutMs);
}
