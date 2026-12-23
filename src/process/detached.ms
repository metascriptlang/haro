when (windows) {
	import { freeWide, widePath } from "std/fs/widePath";
	import { windowsCommandLine } from "std/process/winCommandLine";

	@include("windows.h");
	@include("stdlib.h");

	extern struct StartupInfo from "STARTUPINFOW" {
		cb: uint32;
		dwFlags: uint32;
		hStdInput: Ptr<void> | null;
		hStdOutput: Ptr<void> | null;
		hStdError: Ptr<void> | null;
	}
	extern struct StartupInfoEx from "STARTUPINFOEXW" {
		StartupInfo: StartupInfo;
		lpAttributeList: Ptr<void> | null;
	}
	extern struct ProcessInformation from "PROCESS_INFORMATION" {
		hProcess: Ptr<void> | null;
		hThread: Ptr<void> | null;
	}

	extern const GENERIC_READ: uint32;
	extern const GENERIC_WRITE: uint32;
	extern const FILE_APPEND_DATA: uint32;
	extern const FILE_SHARE_READ: uint32;
	extern const FILE_SHARE_WRITE: uint32;
	extern const HANDLE_FLAG_INHERIT: uint32;
	extern const OPEN_ALWAYS: uint32;
	extern const OPEN_EXISTING: uint32;
	extern const INVALID_HANDLE: Ptr<void> from "INVALID_HANDLE_VALUE";
	extern const STARTF_USESTDHANDLES: uint32;
	extern const EXTENDED_STARTUPINFO_PRESENT: uint32;
	extern const CREATE_NO_WINDOW: uint32;
	extern const CREATE_BREAKAWAY_FROM_JOB: uint32;
	extern const HANDLE_LIST: uint64 from "PROC_THREAD_ATTRIBUTE_HANDLE_LIST";
	extern const ERROR_ACCESS_DENIED: uint32;

	extern function CreateFileW(
		path: Ptr<uint16>,
		access: uint32,
		share: uint32,
		security: Ptr<void> | null,
		creation: uint32,
		flags: uint32,
		template: Ptr<void> | null,
	): Ptr<void>;
	extern function InitializeProcThreadAttributeList(
		list: Ptr<void> | null,
		count: uint32,
		flags: uint32,
		ref size: uint64,
	): int32;
	extern function UpdateProcThreadAttribute(
		list: Ptr<void>,
		flags: uint32,
		attribute: uint64,
		value: Ptr<void>,
		size: uint64,
		previous: Ptr<void> | null,
		returned: Ptr<uint64> | null,
	): int32;
	extern function DeleteProcThreadAttributeList(list: Ptr<void>): void;
	extern function CreateProcessW(
		application: Ptr<uint16> | null,
		commandLine: Ptr<uint16>,
		processSecurity: Ptr<void> | null,
		threadSecurity: Ptr<void> | null,
		inherit: int32,
		flags: uint32,
		environment: Ptr<void> | null,
		cwd: Ptr<uint16> | null,
		startup: Ptr<void>,
		ref started: ProcessInformation,
	): int32;
	extern function SetHandleInformation(
		handle: Ptr<void>,
		mask: uint32,
		flags: uint32,
	): int32;
	extern function CloseHandle(handle: Ptr<void>): int32;
	extern function GetLastError(): uint32;

	function inheritedFile(
		path: string,
		access: uint32,
		creation: uint32,
	): Ptr<void> | null {
		const wide = widePath(path);
		if (wide === null) { return null; }
		const file = CreateFileW(
			wide,
			access,
			FILE_SHARE_READ | FILE_SHARE_WRITE,
			null,
			creation,
			0,
			null,
		);
		freeWide(wide);
		if (file == INVALID_HANDLE) { return null; }
		const _inherited =
			SetHandleInformation(file, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
		return file;
	}

	// The error is the one Windows gives, 0 when it started.
	function created(
		line: Ptr<uint16>,
		startup: Ptr<void>,
		more: uint32,
	): uint32 {
		let started: ProcessInformation = { hProcess: null, hThread: null };
		const flags = EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW | more;
		if (CreateProcessW(
			null, line, null, null, 1, flags, null, null, startup, started,
		) == 0) { return GetLastError(); }
		const process = started.hProcess;
		const thread = started.hThread;
		if (thread !== null) { const _thread = CloseHandle(thread); }
		if (process !== null) { const _process = CloseHandle(process); }
		return 0;
	}

	// Its console has no window, and what it runs shares that console: without
	// one, Windows would open a window for each git it asks.
	// The process inherits only its input and its log: another handle of this
	// one, a pipe of an ssh session say, would live on with it and keep that
	// session from ending. It leaves the job it is started from, whose end would
	// end it, unless that job forbids leaving.
	function startedWith(
		line: Ptr<uint16>,
		nothing: Ptr<void>,
		log: Ptr<void>,
	): uint32 {
		let size: uint64 = 0;
		const _asked = InitializeProcThreadAttributeList(null, 1, 0, size);
		let room: Vec<uint8> = new Array(size as int32);
		const list = room as Span<uint8> as Ptr<uint8> as Ptr<void>;
		if (InitializeProcThreadAttributeList(list, 1, 0, size) == 0) {
			return GetLastError();
		}
		let handles: Vec<Ptr<void>> = [nothing, log];
		const given = handles as Span<Ptr<void>> as Ptr<Ptr<void>> as Ptr<void>;
		const bytes = 2 * (sizeof Ptr<void> as uint64);
		if (UpdateProcThreadAttribute(
			list, 0, HANDLE_LIST, given, bytes, null, null,
		) == 0) {
			const refused = GetLastError();
			DeleteProcThreadAttributeList(list);
			return refused;
		}
		let startup: StartupInfoEx = {
			StartupInfo: {
				cb: sizeof StartupInfoEx as uint32,
				dwFlags: STARTF_USESTDHANDLES,
				hStdInput: nothing,
				hStdOutput: log,
				hStdError: log,
			},
			lpAttributeList: list,
		};
		const at = startup as Ptr<StartupInfoEx> as Ptr<void>;
		let failed = created(line, at, CREATE_BREAKAWAY_FROM_JOB);
		if (failed == ERROR_ACCESS_DENIED) { failed = created(line, at, 0); }
		DeleteProcThreadAttributeList(list);
		return failed;
	}

	// Starts `args` apart from this process, its output appended to `log`.
	export function startDetached(
		args: string[],
		log: string,
	): Result<void, string> {
		const line = widePath(windowsCommandLine(args[0], args.slice(1)));
		if (line === null) {
			return Result.err(`${args[0]}: the command line is not UTF-8`);
		}
		const nothing =
			inheritedFile("NUL", GENERIC_READ | GENERIC_WRITE, OPEN_EXISTING);
		const written = inheritedFile(log, FILE_APPEND_DATA, OPEN_ALWAYS);
		const failed = nothing === null || written === null
			? GetLastError() : startedWith(line, nothing, written);
		if (nothing !== null) { const _nothing = CloseHandle(nothing); }
		if (written !== null) { const _written = CloseHandle(written); }
		freeWide(line);
		return failed == 0 ? Result.ok(null) :
			Result.err(`${args[0]} did not start (Windows error ${failed})`);
	}
} else {
	import { ChildStream, spawn } from "std/process";

	const SHELL_WAIT_MS: int32 = 10000;

	// Starts `args` apart from this process, its output appended to `log`, with
	// `marks` (NAME=value words) in its environment.
	export function startDetached(
		args: string[],
		log: string,
		marks: string = "",
	): Result<void, string> {
		const detach =
			`log=$1; shift; ${marks}"$@" </dev/null >>"$log" 2>&1 &`;
		const launched =
			spawn("/bin/sh", ["-c", detach, "haro-server", log, ...args]);
		if (!launched.ok) {
			return Result.err(
				`starting ${args[0]} failed: ${launched.error.message}`,
			);
		}
		const shell = launched.value;
		const _drained = shell.read(ChildStream.Stdout, SHELL_WAIT_MS);
		const _waited = shell.wait(SHELL_WAIT_MS);
		shell.close();
		return Result.ok(null);
	}
}
