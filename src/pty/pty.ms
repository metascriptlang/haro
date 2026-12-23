import { isDir } from "std/fs";
import { childEnv, envBlock } from "./childEnv";
import { langEntry } from "./locale";
import { ptyOpen, ptyRead, ptyWrite } from "./native";
import {
	ptyChildPid,
	ptyClose,
	ptyExitCode,
	ptyExited,
	ptyResize,
	ptyWait,
} from "./nativePty.h";
import { argvOf } from "./processes";
import { ShellLaunch, bashMajorOf, launchOf } from "./shellIntegration";
import { Pty, PtyError } from "./transport";

when (windows) {
	import { ptyJobPids, ptyTreeNames } from "./native";
	import { inFront, jobProcesses, jobRunning } from "./processes";

	const PTY_TREE_NAMES_CAPACITY = 16384;
	const JOB_PIDS_CAPACITY = 256;

	function treeNames(p: NativePty): string | null {
		let names: Vec<uint8> = new Array(PTY_TREE_NAMES_CAPACITY);
		const n = ptyTreeNames(p.id, names);
		return n < 0 ? null : names[0..n].asString();
	}
} else {
	import { env } from "std/process";
	import { ptyExitSignal, ptyMaster } from "./nativePty.h";
	import { processName } from "./processes";

	@include("unistd.h");
	@include("termios.h");

	extern function tcgetpgrp(fd: int32): int32;
	extern struct Termios from "struct termios" { c_lflag: uint64; }
	extern function tcgetattr(fd: int32, ref modes: Termios): int32;
	extern const ECHO: uint64 from "ECHO";
	extern const ICANON: uint64 from "ICANON";
}

export struct NativePty { id: int32; }

function launchIn(
	commandLine: string,
	shellScripts: string | null,
): ShellLaunch {
	when (!windows) {
		if (shellScripts !== null) {
			const inherited = (name: string): string => { return env.get(name); };
			return launchOf(commandLine, shellScripts, inherited, bashMajorOf);
		}
	}
	return { commandLine: commandLine, env: [] };
}

export function open(
	this typeof NativePty,
	commandLine: string,
	cols: int32,
	rows: int32,
	cwd: string | null = null,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
	shellScripts: string | null = null,
	given: string[] = [],
): Result<NativePty, PtyError> {
	const dir = cwd !== null && isDir(cwd) ? cwd : "";
	let launch = launchIn(commandLine, shellScripts);
	for (const entry of given) { launch.env.push(entry); }
	const lang = langEntry();
	if (lang != "") { launch.env.push(lang); }
	const entries = childEnv(launch.env, dir);
	if (entries === null) { return Result.err(PtyError.OpenBadEnv); }
	const id = ptyOpen(
		launch.commandLine,
		dir,
		envBlock(entries),
		cols,
		rows,
		cols * cellWidth,
		rows * cellHeight,
	);
	if (id < 0) { return Result.err(openError(id)); }
	return Result.ok({ id: id });
}

const PTY_OPEN_TABLE_FULL: int32 = -1;
const PTY_OPEN_BLANK_COMMAND: int32 = -2;
const PTY_OPEN_BAD_ENV: int32 = -3;
const PTY_OPEN_RESOURCES: int32 = -4;
const PTY_OPEN_FORK_FAILED: int32 = -5;
const PTY_OPEN_EXEC_FAILED: int32 = -6;
const PTY_OPEN_THREAD_FAILED: int32 = -7;

function openError(code: int32): PtyError {
	return match (code) {
		PTY_OPEN_TABLE_FULL => PtyError.OpenTableFull,
		PTY_OPEN_BLANK_COMMAND => PtyError.OpenBlankCommand,
		PTY_OPEN_BAD_ENV => PtyError.OpenBadEnv,
		PTY_OPEN_RESOURCES => PtyError.OpenFailed,
		PTY_OPEN_FORK_FAILED => PtyError.OpenForkFailed,
		PTY_OPEN_EXEC_FAILED => PtyError.OpenExecFailed,
		PTY_OPEN_THREAD_FAILED => PtyError.OpenThreadFailed,
		_ => PtyError.OpenFailed,
	};
}

const PTY_WAIT_FAILED: int32 = -2;
const PTY_OUT_OF_MEMORY: int64 = -2;
const PTY_BACKLOGGED: int64 = -3;

function transferred(n: int64): Result<int32, PtyError> {
	return match (n) {
		PTY_OUT_OF_MEMORY => Result.err(PtyError.OutOfMemory),
		PTY_BACKLOGGED => Result.err(PtyError.Backlogged),
		_ when n < 0 => Result.err(PtyError.Closed),
		_ => Result.ok(n as int32),
	};
}

export function read(
	this p: NativePty,
	buf: Span<uint8>,
): Result<int32, PtyError> {
	return transferred(ptyRead(p.id, buf));
}

export function wait(
	this p: NativePty,
	timeoutMs: int32,
): Result<boolean, PtyError> {
	const r = ptyWait(p.id, timeoutMs);
	return match (r) {
		PTY_WAIT_FAILED => Result.err(PtyError.WaitFailed),
		_ when r < 0 => Result.err(PtyError.Closed),
		_ => Result.ok(r == 1),
	};
}

export function write(
	this p: NativePty,
	data: Readonly<Span<uint8>>,
): Result<void, PtyError> {
	const sent = transferred(ptyWrite(p.id, data));
	if (!sent.ok) { return Result.err(sent.error); }
	return Result.ok(null);
}

export function resize(
	this p: NativePty,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<void, PtyError> {
	if (ptyResize(p.id, cols, rows, cols * cellWidth, rows * cellHeight) != 0) {
		return Result.err(PtyError.ResizeFailed);
	}
	return Result.ok(null);
}

export function exitCode(this p: NativePty): int32 | null {
	if (ptyExited(p.id) == 0) { return null; }
	return ptyExitCode(p.id);
}

export function exitSignal(this p: NativePty): int32 {
	when (windows) {
		return 0;
	} else {
		if (ptyExited(p.id) == 0) { return 0; }
		return ptyExitSignal(p.id);
	}
}

export function close(this p: NativePty): void {
	ptyClose(p.id);
}

export function busy(this p: NativePty): boolean {
	when (windows) {
		if (ptyExited(p.id) != 0) { return false; }
		const tree = treeNames(p);
		return tree === null || jobRunning(tree);
	} else {
		if (ptyExited(p.id) != 0) { return false; }
		const group = tcgetpgrp(ptyMaster(p.id));
		return group > 0 && group != ptyChildPid(p.id);
	}
}

export function foregroundGroup(this p: NativePty): int32 {
	if (ptyExited(p.id) != 0) { return 0; }
	when (windows) {
		let pids: Vec<uint32> = new Array(JOB_PIDS_CAPACITY);
		const n = ptyJobPids(p.id, pids);
		if (n <= 0) { return 0; }
		const root = ptyChildPid(p.id) as uint32;
		return inFront(root, jobProcesses(pids[0..n as int32])) as int32;
	} else {
		return tcgetpgrp(ptyMaster(p.id));
	}
}

export function foregroundName(this p: NativePty, group: int32): string {
	when (windows) {
		return "";
	} else {
		return group > 0 ? processName(group) : "";
	}
}

export function foreground(this p: NativePty): string[] {
	const group = p.foregroundGroup();
	return group > 0 ? argvOf(group) : [];
}

export function readsUnseen(this p: NativePty): boolean {
	when (windows) {
		return false;
	} else {
		let modes: Termios = { c_lflag: 0 };
		if (tcgetattr(ptyMaster(p.id), modes) != 0) { return false; }
		return (modes.c_lflag & ECHO) == 0 && (modes.c_lflag & ICANON) != 0;
	}
}

const FOREGROUND_RETRY_MS: float64 = 500;

export function toPty(this p: NativePty): Pty {
	let group: int32 = 0;
	let name = "";
	let argv: string[] = [];
	let readAt: float64 = -FOREGROUND_RETRY_MS;
	return {
		wait: (timeoutMs: int32): Result<boolean, PtyError> => {
			return p.wait(timeoutMs);
		},
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => {
			return p.read(buf[0..n]);
		},
		write: (data: Readonly<Span<uint8>>): Result<void, PtyError> => {
			return p.write(data);
		},
		resize: (
			cols: int32,
			rows: int32,
			cellWidth: int32,
			cellHeight: int32,
		): Result<void, PtyError> => {
			return p.resize(cols, rows, cellWidth, cellHeight);
		},
		exitCode: (): int32 | null => { return p.exitCode(); },
		exitSignal: (): int32 => { return p.exitSignal(); },
		close: (): void => { p.close(); },
		busy: (): boolean => { return p.busy(); },
		foreground: (): string[] => {
			const now = p.foregroundGroup();
			const named = p.foregroundName(now);
			const stale = (now < 0 || argv.length == 0) &&
				performance.now() - readAt >= FOREGROUND_RETRY_MS;
			if (now != group || named != name || stale) {
				group = now;
				name = named;
				readAt = performance.now();
				argv = p.foreground();
			}
			return argv;
		},
		ownsScreen: true,
		takesReplies: true,
	};
}

export function spawn(
	this typeof NativePty,
	commandLine: string,
	cols: int32,
	rows: int32,
	cwd: string | null = null,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
	shellScripts: string | null = null,
): Result<Pty, PtyError> {
	const opened = try NativePty.open(
		commandLine,
		cols,
		rows,
		cwd,
		cellWidth,
		cellHeight,
		shellScripts,
	);
	return Result.ok(opened.toPty());
}
