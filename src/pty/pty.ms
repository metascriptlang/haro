@include("./nativePty.h");
when (windows) {
	@compile("./conpty.c");
} else {
	@compile("./posixPty.c");
}
when (linux) {
	@passL("-lutil");
}

import { isDir } from "std/fs";
import { langEntry } from "./locale";
import { ShellLaunch, bashMajorOf, launchOf } from "./shellIntegration";
import { Pty, PtyError } from "./transport";
import {
	ptyClose,
	ptyExitCode,
	ptyExited,
	ptyResize,
	ptyWait,
} from "./nativePty.h";

extern function ptyOpen(
	commandLine: cstring,
	cwd: cstring,
	env: Readonly<Span<uint8>>,
	cols: int32,
	rows: int32,
	widthPx: int32,
	heightPx: int32,
): int32;
extern function ptyRead(id: int32, buf: Span<uint8>): int64;
extern function ptyWrite(id: int32, data: Readonly<Span<uint8>>): int64;

extern function ptyEnviron(): Ptr<Ptr<char>>;

when (windows) {
	extern function ptyTreeNames(id: int32, buf: Span<uint8>): int64;
} else {
	import { env } from "std/process";
	import { ptyChildPid, ptyExitSignal, ptyMaster } from "./nativePty.h";

	@include("unistd.h");
	@include("termios.h");

	extern function tcgetpgrp(fd: int32): int32;
	import { readFileBytes } from "std/fs";
	extern struct Termios from "struct termios" { c_lflag: uint64; }
	extern function tcgetattr(fd: int32, ref modes: Termios): int32;
	extern const ECHO: uint64 from "ECHO";
	extern const ICANON: uint64 from "ICANON";
}

when (macos) {
	@include("sys/sysctl.h");

	extern function sysctl(
		name: Ptr<int32>,
		count: uint32,
		into: Ptr<void>,
		size: Ptr<void>,
		input: Ptr<void> | null,
		inputSize: uint64,
	): int32;
	extern const CTL_KERN: int32 from "CTL_KERN";
	extern const KERN_ARGMAX: int32 from "KERN_ARGMAX";
	extern const KERN_PROCARGS2: int32 from "KERN_PROCARGS2";

	@include("libproc.h");

	extern function proc_name(pid: int32, into: Ptr<void>, size: uint32): int32;
}

export struct NativePty { id: int32; }

function launchIn(commandLine: string, shellScripts: string | null): ShellLaunch {
	when (!windows) {
		if (shellScripts !== null) {
			const inherited = (name: string): string => { return env.get(name); };
			return launchOf(commandLine, shellScripts, inherited, bashMajorOf);
		}
	}
	return { commandLine: commandLine, env: [] };
}

const REPLACED_NAMES: string[] = [
	"TERM", "COLORTERM", "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "TERM_SESSION_ID", "VTE_VERSION",
];
const ADDED_ENTRIES: string[] = ["TERM=xterm-256color", "COLORTERM=truecolor", "TERM_PROGRAM=Haro"];

function nameOf(entry: string, caseless: boolean): string {
	const eq = entry.indexOf("=");
	const name = eq < 0 ? entry : entry.slice(0, eq);
	return caseless ? name.toUpperCase() : name;
}

export function mergedEnv(
	inherited: Vec<string>,
	given: Vec<string>,
	cwd: string,
	caseless: boolean = false,
): Vec<string> {
	const givenNames = given.map((entry: string): string => nameOf(entry, caseless));
	const kept = inherited.filter((entry: string): boolean => {
		const name = nameOf(entry, caseless);
		return !(cwd != "" && name == "PWD") &&
			!REPLACED_NAMES.includes(name) &&
			!givenNames.includes(name);
	});
	let merged: Vec<string> = [...kept, ...ADDED_ENTRIES, ...given];
	if (cwd != "") { merged.push(`PWD=${cwd}`); }
	return merged;
}

function inheritedEnv(): Vec<string> | null {
	const vars = ptyEnviron();
	if (vars == null) { return null; }
	let entries: Vec<string> = [];
	for (let i = 0; vars[i] != null; i++) {
		const entry: cstring = vars[i] as cstring;
		entries.push(entry as string);
	}
	return entries;
}

export function comSpecCommand(inherited: Vec<string>): string {
	const entry = inherited.find((e: string): boolean => nameOf(e, true) == "COMSPEC");
	const value = entry === undefined ? "" : entry.slice(entry.indexOf("=") + 1);
	return value == "" ? "cmd.exe" : value.includes(" ") ? `"${value}"` : value;
}

when (windows) {
	export function defaultCommand(): string {
		return comSpecCommand(inheritedEnv() ?? []);
	}
}

export function sortedByName(entries: Vec<string>): Vec<string> {
	let sorted: Vec<string> = [...entries];
	sorted.sort((a: string, b: string): number => {
		const left = nameOf(a, true);
		const right = nameOf(b, true);
		return left < right ? -1 : left > right ? 1 : 0;
	});
	return sorted;
}

function childEnv(given: Vec<string>, cwd: string): Vec<string> | null {
	const inherited = inheritedEnv();
	if (inherited === null) { return null; }
	when (windows) {
		return sortedByName(mergedEnv(inherited, given, "", true));
	} else {
		return mergedEnv(inherited, given, cwd);
	}
}

export function envBlock(entries: Vec<string>): Vec<uint8> {
	let block: Vec<uint8> = [];
	for (const entry of entries) {
		block = [...block, ...entry.asBytes(), 0];
	}
	return block;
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

export function read(this p: NativePty, buf: Span<uint8>): Result<int32, PtyError> {
	return transferred(ptyRead(p.id, buf));
}

export function wait(this p: NativePty, timeoutMs: int32): Result<boolean, PtyError> {
	const r = ptyWait(p.id, timeoutMs);
	return match (r) {
		PTY_WAIT_FAILED => Result.err(PtyError.WaitFailed),
		_ when r < 0 => Result.err(PtyError.Closed),
		_ => Result.ok(r == 1),
	};
}

export function write(this p: NativePty, data: Readonly<Span<uint8>>): Result<void, PtyError> {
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

const STATELESS_SHELLS: string[] = ["bash", "sh", "zsh", "fish", "tmux", "nu", "cmd", "pwsh", "powershell"];
const PTY_TREE_NAMES_CAPACITY = 16384;

export function jobRunning(tree: string): boolean {
	return tree.split("\n").some((name: string): boolean => {
		const lower = name.toLowerCase();
		const base = lower.endsWith(".exe") ? lower.slice(0, lower.length - 4) : lower;
		return base != "" && !STATELESS_SHELLS.includes(base);
	});
}

export function busy(this p: NativePty): boolean {
	when (windows) {
		if (ptyExited(p.id) != 0) { return false; }
		let names: Vec<uint8> = new Array(PTY_TREE_NAMES_CAPACITY);
		const n = ptyTreeNames(p.id, names);
		if (n < 0) { return true; }
		return jobRunning(names[0..n].asString());
	} else {
		if (ptyExited(p.id) != 0) { return false; }
		const group = tcgetpgrp(ptyMaster(p.id));
		return group > 0 && group != ptyChildPid(p.id);
	}
}

function littleEndian(bytes: Readonly<Span<uint8>>): int32 {
	return (bytes[0] as int32) | (bytes[1] as int32) << 8 |
		(bytes[2] as int32) << 16 | (bytes[3] as int32) << 24;
}

export function procArgs(bytes: Readonly<Span<uint8>>): string[] {
	if (bytes.length < 4) { return []; }
	const count = littleEndian(bytes);
	let at: int32 = 4;
	while (at < bytes.length && bytes[at] != 0) { at += 1; }
	while (at < bytes.length && bytes[at] == 0) { at += 1; }
	return nulSeparated(bytes[at..bytes.length], count);
}

export function nulSeparated(
	bytes: Readonly<Span<uint8>>,
	limit: int32,
): string[] {
	const words: string[] = [];
	let from: int32 = 0;
	for (let i: int32 = 0; i < bytes.length && words.length < limit; i++) {
		if (bytes[i] != 0) { continue; }
		words.push(bytes[from..i].asString());
		from = i + 1;
	}
	if (from < bytes.length && words.length < limit) {
		words.push(bytes[from..bytes.length].asString());
	}
	return words;
}

when (macos) {
	function sysctlInto(mib: Span<int32>, into: Span<uint8>): int64 {
		let size: uint64[1] = [into.length as uint64];
		const failed = sysctl(mib as Ptr<int32>, mib.length as uint32,
			into as Ptr<void>, size as Ptr<void>, null, 0);
		return failed != 0 ? -1 : size[0] as int64;
	}
}

export function argvOf(pid: int32): string[] {
	when (macos) {
		let limit: int32[1] = [0];
		let size: uint64[1] = [4];
		let argmax: int32[2] = [CTL_KERN, KERN_ARGMAX];
		if (sysctl(argmax as Ptr<int32>, 2, limit as Ptr<void>,
			size as Ptr<void>, null, 0) != 0 || limit[0] <= 4) { return []; }
		let args: Vec<uint8> = new Array(limit[0]);
		let mib: int32[3] = [CTL_KERN, KERN_PROCARGS2, pid];
		const n = sysctlInto(mib, args);
		return n < 0 ? [] : procArgs(args[0..n as int32]);
	} else when (linux) {
		const read = readFileBytes(`/proc/${pid}/cmdline`);
		if (!read.ok) { return []; }
		const bytes: Vec<uint8> = [...read.value];
		return nulSeparated(bytes, 0x7fffffff);
	} else {
		return [];
	}
}

const PROCESS_NAME_BYTES: int32 = 256;

function nameOf(pid: int32): string {
	when (macos) {
		let name: uint8[256] = [];
		const n = proc_name(pid, name as Ptr<void>, PROCESS_NAME_BYTES as uint32);
		return n <= 0 ? "" : name[0..n].asString();
	} else when (linux) {
		const read = readFileBytes(`/proc/${pid}/comm`);
		return read.ok ? read.value.toString().trimEnd() : "";
	} else {
		return "";
	}
}

const CONSOLE_HOSTS: string[] = ["conhost", "openconsole"];

export function newestProgram(tree: string): string {
	let newest = "";
	for (const name of tree.split("\n")) {
		const lower = name.toLowerCase();
		const base = lower.endsWith(".exe") ? name.slice(0, name.length - 4) : name;
		if (base != "" && !CONSOLE_HOSTS.includes(base.toLowerCase())) {
			newest = base;
		}
	}
	return newest;
}

export function foregroundGroup(this p: NativePty): int32 {
	when (windows) {
		return -1;
	} else {
		if (ptyExited(p.id) != 0) { return 0; }
		return tcgetpgrp(ptyMaster(p.id));
	}
}

export function foregroundName(this p: NativePty, group: int32): string {
	when (windows) {
		return "";
	} else {
		return group > 0 ? nameOf(group) : "";
	}
}

export function foreground(this p: NativePty): string[] {
	when (windows) {
		if (ptyExited(p.id) != 0) { return []; }
		let names: Vec<uint8> = new Array(PTY_TREE_NAMES_CAPACITY);
		const n = ptyTreeNames(p.id, names);
		if (n < 0) { return []; }
		const newest = newestProgram(names[0..n].asString());
		return newest == "" ? [] : [newest];
	} else {
		const group = p.foregroundGroup();
		return group > 0 ? argvOf(group) : [];
	}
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
		wait: (timeoutMs: int32): Result<boolean, PtyError> => { return p.wait(timeoutMs); },
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => { return p.read(buf[0..n]); },
		write: (data: Readonly<Span<uint8>>): Result<void, PtyError> => { return p.write(data); },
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
