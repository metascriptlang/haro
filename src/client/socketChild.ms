import { readFile, remove } from "std/fs";
import { join } from "std/fs/path";
import { close as closeFd, recvAsync } from "std/net";
import { tmpDir } from "std/os";
import { Ran } from "./serverProcess";

when (!windows) {
	@include("spawn.h");
	@include("sys/socket.h");
	@include("sys/wait.h");
	@include("fcntl.h");
	@include("unistd.h");

	extern type cchar: int8 from "char";
	extern struct SpawnFiles from "posix_spawn_file_actions_t" {}
	extern struct SpawnAttr from "posix_spawnattr_t" {}
	extern const AF_UNIX: int32 from "AF_UNIX";
	extern const SOCK_STREAM: int32 from "SOCK_STREAM";
	extern const SHUT_WR: int32 from "SHUT_WR";
	extern const F_SETFD: int32 from "F_SETFD";
	extern const FD_CLOEXEC: int32 from "FD_CLOEXEC";
	extern const O_WRONLY: int32 from "O_WRONLY";
	extern const O_CREAT: int32 from "O_CREAT";
	extern const O_TRUNC: int32 from "O_TRUNC";
	extern const WNOHANG: int32 from "WNOHANG";
	extern function socketpair(
		domain: int32,
		kind: int32,
		protocol: int32,
		pair: Ptr<int32>,
	): int32;
	extern function shutdown(fd: int32, how: int32): int32;
	extern function fcntl(fd: int32, command: int32, arg: int32): int32;
	extern function closeRaw(fd: int32): int32 from "close";
	extern function waitpid(
		pid: int32,
		status: Ptr<int32>,
		options: int32,
	): int32;
	extern function exitedNormally(status: int32): int32 from "WIFEXITED";
	extern function exitStatus(status: int32): int32 from "WEXITSTATUS";
	extern function signalled(status: int32): int32 from "WIFSIGNALED";
	extern function termSignal(status: int32): int32 from "WTERMSIG";
	extern function posix_spawn_file_actions_init(files: Ptr<SpawnFiles>): int32;
	extern function posix_spawn_file_actions_destroy(
		files: Ptr<SpawnFiles>,
	): int32;
	extern function posix_spawn_file_actions_adddup2(
		files: Ptr<SpawnFiles>,
		fd: int32,
		to: int32,
	): int32;
	extern function posix_spawn_file_actions_addopen(
		files: Ptr<SpawnFiles>,
		fd: int32,
		path: cstring,
		flags: int32,
		mode: int32,
	): int32;
	extern function posix_spawnattr_init(attr: Ptr<SpawnAttr>): int32;
	extern function posix_spawnattr_destroy(attr: Ptr<SpawnAttr>): int32;
	extern function posix_spawnattr_setflags(
		attr: Ptr<SpawnAttr>,
		flags: int16,
	): int32;
	extern function posix_spawnp(
		pid: Ptr<int32>,
		file: cstring,
		files: Ptr<SpawnFiles>,
		attr: Ptr<SpawnAttr>,
		argv: Ptr<Ptr<cchar>>,
		envp: Ptr<Ptr<cchar>>,
	): int32;
}

when (macos) {
	@include("crt_externs.h");

	extern const POSIX_SPAWN_CLOEXEC_DEFAULT: int16 from "POSIX_SPAWN_CLOEXEC_DEFAULT";
	extern function nsEnviron(): Ptr<Ptr<Ptr<cchar>>> from "_NSGetEnviron";

	function environment(): Ptr<Ptr<cchar>> {
		return nsEnviron()[0];
	}

	function spawnFlags(attr: Ptr<SpawnAttr>): int32 {
		return posix_spawnattr_setflags(attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
	}
} else when (!windows) {
	extern const environ: Ptr<Ptr<cchar>> from "environ";

	function environment(): Ptr<Ptr<cchar>> {
		return environ;
	}

	function spawnFlags(attr: Ptr<SpawnAttr>): int32 {
		return 0;
	}
}

const READ_CHUNK: int32 = 64 * 1024;
const REAP_POLL_MS: int32 = 10;
const LINGER_POLL_MS: int32 = 500;

let spawns: int32 = 0;

export struct SocketChild {
	pid: int32;
	fd: int32;
	errPath: string;
}

when (!windows) {
	function socketPair(): [int32, int32] | null {
		let pair: Vec<int32> = [-1, -1];
		const ends = pair as Span<int32> as Ptr<int32>;
		if (socketpair(AF_UNIX, SOCK_STREAM, 0, ends) != 0) {
			return null;
		}
		const _parent = fcntl(pair[0], F_SETFD, FD_CLOEXEC);
		const _child = fcntl(pair[1], F_SETFD, FD_CLOEXEC);
		return [pair[0], pair[1]];
	}

	function spawnedOn(args: string[], child: int32, errPath: string): int32 {
		let files: SpawnFiles = {};
		let attr: SpawnAttr = {};
		const fileActions = files as Ptr<SpawnFiles>;
		const attributes = attr as Ptr<SpawnAttr>;
		let rc = posix_spawn_file_actions_init(fileActions);
		if (rc != 0) { return -rc; }
		rc = posix_spawnattr_init(attributes);
		if (rc != 0) {
			const _files = posix_spawn_file_actions_destroy(fileActions);
			return -rc;
		}
		rc = posix_spawn_file_actions_adddup2(fileActions, child, 0);
		if (rc == 0) {
			rc = posix_spawn_file_actions_adddup2(fileActions, child, 1);
		}
		if (rc == 0) {
			rc = posix_spawn_file_actions_addopen(
				fileActions,
				2,
				errPath,
				O_WRONLY | O_CREAT | O_TRUNC,
				0o600,
			);
		}
		if (rc == 0) { rc = spawnFlags(attributes); }
		let argv: Vec<Ptr<cchar> | null> = [];
		for (const a of args) { argv.push((a as cstring) as Ptr<cchar>); }
		argv.push(null);
		let pid: Vec<int32> = [0];
		if (rc == 0) {
			rc = posix_spawnp(
				pid as Span<int32> as Ptr<int32>,
				args[0],
				fileActions,
				attributes,
				argv as Span<Ptr<cchar> | null> as Ptr<Ptr<cchar>>,
				environment(),
			);
		}
		const _files = posix_spawn_file_actions_destroy(fileActions);
		const _attr = posix_spawnattr_destroy(attributes);
		return rc == 0 ? pid[0] : -rc;
	}
}

export function spawnOnSocket(args: string[]): Result<SocketChild, string> {
	when (windows) {
		return Result.err("ssh hosts are not available on Windows yet");
	} else {
		const unsafe = (a: string): boolean =>
			a.includes("\n") || a.includes("\0");
		if (args.some(unsafe)) {
			return Result.err("an ssh argument holds a line break or a NUL");
		}
		spawns += 1;
		const errPath = join(tmpDir(), `haro-ssh-${Date.now()}-${spawns}.err`);
		const pair = socketPair();
		if (pair === null) { return Result.err("no socket pair for ssh"); }
		const pid = spawnedOn(args, pair[1], errPath);
		const _child = closeRaw(pair[1]);
		if (pid <= 0) {
			const _parent = closeRaw(pair[0]);
			return Result.err(`${args[0]} did not start (errno ${-pid})`);
		}
		return Result.ok({ pid: pid, fd: pair[0], errPath: errPath });
	}
}

async function reaped(pid: int32, pollMs: int32): Promise<int32> {
	when (windows) {
		return -1;
	} else {
		let status: Vec<int32> = [0];
		while (true) {
			const got = waitpid(pid, status as Span<int32> as Ptr<int32>, WNOHANG);
			if (got < 0) { return -1; }
			if (got > 0) { break; }
			await sleepAsync(pollMs);
		}
		if (exitedNormally(status[0]) != 0) { return exitStatus(status[0]); }
		if (signalled(status[0]) != 0) { return 128 + termSignal(status[0]); }
		return -1;
	}
}

function lastLine(path: string): string {
	const text = readFile(path);
	const _removed = remove(path);
	if (!text.ok) { return ""; }
	const lines = text.value
		.split("\n")
		.filter((l: string): boolean => l.trim() != "");
	return lines.length == 0 ? "" : lines[lines.length - 1].trim();
}

export async function run(args: string[]): Promise<Result<Ran, string>> {
	const s = try spawnOnSocket(args);
	when (!windows) { const _shut = shutdown(s.fd, SHUT_WR); }
	let out = "";
	while (true) {
		const chunk = await recvAsync(s.fd, READ_CHUNK);
		if (chunk.length == 0) { break; }
		out += chunk.asString();
	}
	closeFd(s.fd);
	const code = await reaped(s.pid, REAP_POLL_MS);
	return Result.ok({ code: code, out: out, err: lastLine(s.errPath) });
}

export async function linger(child: SocketChild): Promise<void> {
	const _code = await reaped(child.pid, LINGER_POLL_MS);
	const _removed = remove(child.errPath);
}
