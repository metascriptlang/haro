when (windows) {
	import { freeWide, widePath } from "std/fs/widePath";
	import { resourceRoot } from "./resources";

	@include("windows.h");

	extern function SetCurrentDirectoryW(path: Ptr<uint16>): int32;
} else {
	@include("unistd.h");

	extern function setsid(): int32;
}

// Lets go of what started this process: on Unix its session, on Windows its
// working folder, which nobody could move or delete while this process runs
// (the app's own, when a window started the server).
export function leaveSession(): void {
	when (windows) {
		const folder = widePath(resourceRoot());
		if (folder === null) { return; }
		const _moved = SetCurrentDirectoryW(folder);
		freeWide(folder);
	} else {
		const _session = setsid();
	}
}
