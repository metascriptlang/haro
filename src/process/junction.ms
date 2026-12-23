when (windows) {
	import { freeWide, widePath } from "std/fs/widePath";

	@include("windows.h");
	@include("winioctl.h");

	extern type Dword: uint32 from "DWORD";
	extern const GENERIC_WRITE: uint32;
	extern const FILE_SHARE_READ: uint32;
	extern const FILE_SHARE_WRITE: uint32;
	extern const FILE_SHARE_DELETE: uint32;
	extern const OPEN_EXISTING: uint32;
	extern const FILE_FLAG_BACKUP_SEMANTICS: uint32;
	extern const FILE_FLAG_OPEN_REPARSE_POINT: uint32;
	extern const INVALID_HANDLE: Ptr<void> from "INVALID_HANDLE_VALUE";
	extern const FSCTL_SET_REPARSE_POINT: uint32;
	extern const MOUNT_POINT: uint32 from "IO_REPARSE_TAG_MOUNT_POINT";

	extern function CreateFileW(
		path: Ptr<uint16>,
		access: uint32,
		share: uint32,
		security: Ptr<void> | null,
		creation: uint32,
		flags: uint32,
		template: Ptr<void> | null,
	): Ptr<void>;
	extern function DeviceIoControl(
		file: Ptr<void>,
		code: uint32,
		input: Ptr<uint8>,
		inputSize: uint32,
		output: Ptr<void> | null,
		outputSize: uint32,
		ref returned: Dword,
		overlapped: Ptr<void> | null,
	): int32;
	extern function CloseHandle(handle: Ptr<void>): int32;
	extern function GetLastError(): uint32;

	const NAME_FIELDS_BYTES: int32 = 8;

	function push16(ref bytes: Vec<uint8>, value: int32): void {
		bytes.push((value & 0xff) as uint8);
		bytes.push((value >> 8 & 0xff) as uint8);
	}

	function pushText(ref bytes: Vec<uint8>, text: string): int32 {
		const wide = widePath(text);
		if (wide === null) { return -1; }
		let units: int32 = 0;
		while (wide[units] != 0) {
			push16(bytes, wide[units] as int32);
			units += 1;
		}
		push16(bytes, 0);
		freeWide(wide);
		return units * 2;
	}

	// REPARSE_DATA_BUFFER of a mount point: its header, where the two names lie
	// in what follows, then the path the kernel opens and the one a person reads.
	function mountPoint(target: string): Vec<uint8> | null {
		const shown = target.replaceAll("/", "\\");
		let names: Vec<uint8> = [];
		const opened = pushText(names, `\\??\\${shown}`);
		const read = pushText(names, shown);
		if (opened < 0 || read < 0) { return null; }
		let bytes: Vec<uint8> = [];
		push16(bytes, (MOUNT_POINT & 0xffff) as int32);
		push16(bytes, (MOUNT_POINT >> 16) as int32);
		push16(bytes, NAME_FIELDS_BYTES + names.length);
		push16(bytes, 0);
		push16(bytes, 0);
		push16(bytes, opened);
		push16(bytes, opened + 2);
		push16(bytes, read);
		for (const b of names) { bytes.push(b); }
		return bytes;
	}

	// Points the empty directory or junction `link` at the directory `target`, in
	// one step: `link` never leads nowhere. A symbolic link would need a
	// privilege an ordinary account does not have.
	export function pointed(
		link: string,
		target: string,
	): Result<void, string> {
		let bytes = mountPoint(target);
		const wide = widePath(link);
		if (bytes === null || wide === null) {
			freeWide(wide);
			return Result.err(`${link}: a path is not UTF-8`);
		}
		const file = CreateFileW(
			wide,
			GENERIC_WRITE,
			FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
			null,
			OPEN_EXISTING,
			FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT,
			null,
		);
		freeWide(wide);
		if (file == INVALID_HANDLE) {
			return Result.err(`cannot open ${link} (Windows error ${GetLastError()})`);
		}
		let returned: Dword = 0;
		const input = bytes as Span<uint8> as Ptr<uint8>;
		const done = DeviceIoControl(
			file, FSCTL_SET_REPARSE_POINT, input, bytes.length as uint32,
			null, 0, returned, null,
		);
		const failed = GetLastError();
		const _closed = CloseHandle(file);
		return done != 0 ? Result.ok(null) :
			Result.err(`cannot point ${link} at ${target} (Windows error ${failed})`);
	}
}
