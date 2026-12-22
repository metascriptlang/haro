when (linux) {
	import { readFileBytes } from "std/fs";
}

when (macos) {
	@include("sys/sysctl.h");
	@include("libproc.h");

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
	extern function proc_name(pid: int32, into: Ptr<void>, size: uint32): int32;
}

const STATELESS_SHELLS: string[] = [
	"bash", "sh", "zsh", "fish", "tmux", "nu", "cmd", "pwsh", "powershell",
];
const CONSOLE_HOSTS: string[] = ["conhost", "openconsole"];
const PROCESS_NAME_BYTES: int32 = 256;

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

export function newestProgram(tree: string): string {
	let newest = "";
	for (const name of tree.split("\n")) {
		const base = withoutExe(name);
		if (base != "" && !CONSOLE_HOSTS.includes(base.toLowerCase())) {
			newest = base;
		}
	}
	return newest;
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
