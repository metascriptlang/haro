when (linux) {
	import { readDir, readFileBytes } from "std/fs";
}

when (macos) {
	@include("sys/sysctl.h");
	@include("libproc.h");

	extern function sysctl(
		name: Ptr<int32>,
		count: uint32,
		into: Ptr<void> | null,
		size: Ptr<void>,
		input: Ptr<void> | null,
		inputSize: uint64,
	): int32;
	extern const CTL_KERN: int32 from "CTL_KERN";
	extern const KERN_ARGMAX: int32 from "KERN_ARGMAX";
	extern const KERN_PROCARGS2: int32 from "KERN_PROCARGS2";
	extern function proc_name(pid: int32, into: Ptr<void>, size: uint32): int32;
	extern function proc_listallpids(into: Ptr<void> | null, size: int32): int32;
	extern struct BsdInfo from "struct proc_bsdinfo" { pbi_ppid: uint32; }
	extern function proc_pidinfo(
		pid: int32,
		what: int32,
		argument: uint64,
		ref info: BsdInfo,
		size: int32,
	): int32;
	extern const PROC_PIDTBSDINFO: int32 from "PROC_PIDTBSDINFO";

	const PIDS_STARTED_MEANWHILE: int32 = 64;
}

when (windows) {
	import { utf8Of } from "std/fs/widePath";

	@include("windows.h");
	@include("winternl.h");
	@include("shellapi.h");
	@passL("-lntdll");
	@passL("-lshell32");

	extern type Dword: uint32 from "DWORD";
	extern struct FileTime from "FILETIME" {
		dwLowDateTime: uint32;
		dwHighDateTime: uint32;
	}
	extern const PROCESS_QUERY_LIMITED_INFORMATION: uint32;
	extern function OpenProcess(
		access: uint32,
		inherit: int32,
		pid: uint32,
	): Ptr<void> | null;
	extern function CloseHandle(handle: Ptr<void>): int32;
	extern function askProcess(
		process: Ptr<void>,
		what: int32,
		into: Ptr<void> | null,
		size: uint32,
		ref needed: Dword,
	): int32 from "NtQueryInformationProcess";
	extern function GetProcessTimes(
		process: Ptr<void>,
		ref created: FileTime,
		ref exited: FileTime,
		ref kernel: FileTime,
		ref user: FileTime,
	): int32;
	extern function QueryFullProcessImageNameW(
		process: Ptr<void>,
		flags: uint32,
		path: Ptr<uint16>,
		ref units: Dword,
	): int32;
	extern function CommandLineToArgvW(
		line: Ptr<uint16>,
		ref count: int32,
	): Ptr<Ptr<uint16>> | null;
	extern function LocalFree(memory: Ptr<void>): Ptr<void> | null;

	const BASIC_INFORMATION: int32 = 0;
	const BASIC_WORDS: int32 = 6;
	const PARENT_WORD: int32 = 5;
	const COMMAND_LINE_INFORMATION: int32 = 60;
	const COMMAND_LINE_AT: int32 = 8;
	const IMAGE_PATH_UNITS: int32 = 1024;

	function parentOf(process: Ptr<void>): uint32 | null {
		let words: Vec<uint64> = new Array(BASIC_WORDS);
		let needed: Dword = 0;
		const into = words as Span<uint64> as Ptr<uint64> as Ptr<void>;
		const size = (BASIC_WORDS * sizeof uint64) as uint32;
		const failed = askProcess(process, BASIC_INFORMATION, into, size, needed);
		return failed != 0 ? null : words[PARENT_WORD] as uint32;
	}

	function startOf(process: Ptr<void>): uint64 | null {
		let created: FileTime = { dwLowDateTime: 0, dwHighDateTime: 0 };
		let other: FileTime = { dwLowDateTime: 0, dwHighDateTime: 0 };
		let kernel: FileTime = { dwLowDateTime: 0, dwHighDateTime: 0 };
		let user: FileTime = { dwLowDateTime: 0, dwHighDateTime: 0 };
		if (GetProcessTimes(process, created, other, kernel, user) == 0) {
			return null;
		}
		return (created.dwHighDateTime as uint64) << 32 |
			(created.dwLowDateTime as uint64);
	}

	function imageOf(process: Ptr<void>): string {
		let path: Vec<uint16> = new Array(IMAGE_PATH_UNITS);
		let units: Dword = (IMAGE_PATH_UNITS - 1) as Dword;
		const at = path as Span<uint16> as Ptr<uint16>;
		if (QueryFullProcessImageNameW(process, 0, at, units) == 0) { return ""; }
		return utf8Of(at);
	}

	function jobProcess(pid: uint32): JobProcess | null {
		const process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
		if (process === null) { return null; }
		const parent = parentOf(process);
		const started = startOf(process);
		const image = imageOf(process);
		const _closed = CloseHandle(process);
		if (parent === null || started === null || image == "") { return null; }
		const name = image.slice(image.lastIndexOf("\\") + 1);
		return { pid, parent, started, name };
	}

	export function jobProcesses(pids: Readonly<Span<uint32>>): JobProcess[] {
		const job: JobProcess[] = [];
		for (const pid of pids) {
			const process = jobProcess(pid);
			if (process !== null) { job.push(process); }
		}
		return job;
	}

	// The information is a UNICODE_STRING, its text after it.
	function commandLineOf(process: Ptr<void>): string[] {
		let needed: Dword = 0;
		const _asked =
			askProcess(process, COMMAND_LINE_INFORMATION, null, 0, needed);
		if (needed as int32 <= COMMAND_LINE_AT) { return []; }
		let bytes: Vec<uint8> = new Array(needed as int32 + 2);
		const into = bytes as Span<uint8> as Ptr<uint8> as Ptr<void>;
		const size = needed as uint32;
		if (askProcess(
			process, COMMAND_LINE_INFORMATION, into, size, needed,
		) != 0 || (bytes[0] == 0 && bytes[1] == 0)) { return []; }
		const text = (into as Ptr<Ptr<uint16>>)[1];
		let count: int32 = 0;
		const words = CommandLineToArgvW(text, count);
		if (words === null) { return []; }
		const argv: string[] = [];
		for (let i = 0; i < count; i++) { argv.push(utf8Of(words[i])); }
		const _freed = LocalFree(words as Ptr<void>);
		return argv;
	}
}

const STATELESS_SHELLS: string[] = [
	"bash", "sh", "zsh", "fish", "tmux", "nu", "cmd", "pwsh", "powershell",
];
const CONSOLE_HOSTS: string[] = ["conhost", "openconsole"];
const PROCESS_NAME_BYTES: int32 = 256;
const ALL_WORDS: int32 = 0x7fffffff;

function withoutExe(name: string): string {
	const exe = name.toLowerCase().endsWith(".exe");
	return exe ? name.slice(0, name.length - 4) : name;
}

export function jobRunning(tree: string): boolean {
	return tree.split("\n").some((name: string): boolean => {
		const base = withoutExe(name).toLowerCase();
		return base != "" && !STATELESS_SHELLS.includes(base);
	});
}

export struct JobProcess {
	pid: uint32;
	parent: uint32;
	started: uint64;
	name: string;
}

function newestChild(of: JobProcess, job: JobProcess[]): JobProcess | null {
	let newest: JobProcess | null = null;
	for (const p of job) {
		if (p.parent != of.pid || p.pid == of.pid || p.started < of.started ||
			CONSOLE_HOSTS.includes(withoutExe(p.name).toLowerCase())) { continue; }
		if (newest === null || p.started > newest.started) { newest = p; }
	}
	return newest;
}

// Windows has no foreground process group. What stands in for one is the newest
// program a shell started, through the shells it was started from; a program of
// any other kind keeps its place when it starts helpers.
export function inFront(root: uint32, job: JobProcess[]): uint32 {
	let front = job.find((p: JobProcess): boolean => p.pid == root);
	for (let depth = 0; depth < job.length && front !== undefined; depth++) {
		if (!STATELESS_SHELLS.includes(withoutExe(front.name).toLowerCase())) { break; }
		const next = newestChild(front, job);
		if (next === null) { break; }
		front = next;
	}
	return front === undefined ? root : front.pid;
}

function littleEndian(bytes: Readonly<Span<uint8>>): int32 {
	return (bytes[0] as int32) | (bytes[1] as int32) << 8 |
		(bytes[2] as int32) << 16 | (bytes[3] as int32) << 24;
}

struct ProcWords {
	argc: int32;
	words: string[];
}

function procWords(bytes: Readonly<Span<uint8>>): ProcWords {
	if (bytes.length < 4) { return { argc: 0, words: [] }; }
	let at: int32 = 4;
	while (at < bytes.length && bytes[at] != 0) { at += 1; }
	while (at < bytes.length && bytes[at] == 0) { at += 1; }
	return {
		argc: littleEndian(bytes),
		words: nulSeparated(bytes[at..bytes.length], ALL_WORDS),
	};
}

export function procArgs(bytes: Readonly<Span<uint8>>): string[] {
	const all = procWords(bytes);
	return all.words.slice(0, all.argc);
}

export function procEnviron(bytes: Readonly<Span<uint8>>): string[] {
	const all = procWords(bytes);
	return all.words.slice(all.argc).filter(
		(word: string): boolean => word != "",
	);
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

	function argumentLimit(): int32 {
		let limit: int32[1] = [0];
		let size: uint64[1] = [4];
		let argmax: int32[2] = [CTL_KERN, KERN_ARGMAX];
		const failed = sysctl(argmax as Ptr<int32>, 2, limit as Ptr<void>,
			size as Ptr<void>, null, 0);
		return failed != 0 ? 0 : limit[0];
	}

	function procArgs2(pid: int32, into: Span<uint8>): int32 {
		let mib: int32[3] = [CTL_KERN, KERN_PROCARGS2, pid];
		return Math.max(sysctlInto(mib, into), 0) as int32;
	}
}

export function argvOf(pid: int32): string[] {
	when (macos) {
		let args: Vec<uint8> = new Array(argumentLimit());
		return procArgs(args[0..procArgs2(pid, args)]);
	} else when (linux) {
		const read = readFileBytes(`/proc/${pid}/cmdline`);
		if (!read.ok) { return []; }
		const bytes: Vec<uint8> = [...read.value];
		return nulSeparated(bytes, ALL_WORDS);
	} else when (windows) {
		const process =
			OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid as uint32);
		if (process === null) { return []; }
		const argv = commandLineOf(process);
		const image = argv.length == 0 ? imageOf(process) : "";
		const _closed = CloseHandle(process);
		return image == "" ? argv : [image];
	} else {
		return [];
	}
}

export function processName(pid: int32): string {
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

when (!windows) {
	export struct LiveProcess {
		pid: int32;
		parent: int32;
		name: string;
	}

	// Empty when the system hides it.
	export function environOf(pid: int32): string[] {
		when (macos) {
			let size: uint64[1] = [0];
			let mib: int32[3] = [CTL_KERN, KERN_PROCARGS2, pid];
			if (sysctl(mib as Ptr<int32>, 3, null, size as Ptr<void>, null, 0) != 0) {
				return [];
			}
			let args: Vec<uint8> = new Array(size[0] as int32);
			return procEnviron(args[0..procArgs2(pid, args)]);
		} else {
			const read = readFileBytes(`/proc/${pid}/environ`);
			if (!read.ok) { return []; }
			const bytes: Vec<uint8> = [...read.value];
			return nulSeparated(bytes, ALL_WORDS);
		}
	}

	export function liveProcesses(): LiveProcess[] {
		const live: LiveProcess[] = [];
		when (macos) {
			const room = proc_listallpids(null, 0) + PIDS_STARTED_MEANWHILE;
			let pids: Vec<int32> = new Array(room);
			const into = pids as Span<int32> as Ptr<int32> as Ptr<void>;
			const count = proc_listallpids(into, room * (sizeof int32 as int32));
			for (const pid of pids[0..Math.max(count, 0) as int32]) {
				let info: BsdInfo = { pbi_ppid: 0 };
				const size = sizeof BsdInfo as int32;
				if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, info, size) != size) { continue; }
				live.push({
					pid,
					parent: info.pbi_ppid as int32,
					name: processName(pid),
				});
			}
		} else when (linux) {
			for (const entry of readDir("/proc")) {
				const pid = parseInt(entry) as int32;
				if (pid <= 0) { continue; }
				const stat = readFileBytes(`/proc/${entry}/stat`);
				if (!stat.ok) { continue; }
				const text = stat.value.toString();
				const fields = text.slice(text.lastIndexOf(")") + 2).split(" ");
				if (fields.length < 2 || fields[0] == "Z" || fields[0] == "X") { continue; }
				live.push({
					pid,
					parent: parseInt(fields[1]) as int32,
					name: text.slice(text.indexOf("(") + 1, text.lastIndexOf(")")),
				});
			}
		}
		return live;
	}
}
