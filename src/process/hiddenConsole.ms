when (windows) {
	@include("windows.h");

	extern function GetModuleHandleA(name: cstring): Ptr<void> | null;
	extern function GetProcAddress(
		module: Ptr<void>,
		name: cstring,
	): Ptr<void> | null;

	const NO_WINDOW: uint32 = 2;
	const OPTIONS_WORDS: int32 = 3;

	type Allocate = (options: Ptr<uint32>, result: Ptr<void> | null) => int32;
}

// A window app has no console, so Windows opens a window for each console
// program it runs. With a console of its own that shows no window, they share
// it. Windows before 11 24H2 cannot make one, and those windows show there.
export function shareHiddenConsole(): void {
	when (windows) {
		const kernel = GetModuleHandleA("kernel32.dll");
		if (kernel === null) { return; }
		const found = GetProcAddress(kernel, "AllocConsoleWithOptions");
		if (found === null) { return; }
		let options: Vec<uint32> = new Array(OPTIONS_WORDS);
		options[0] = NO_WINDOW;
		const at = options as Span<uint32> as Ptr<uint32>;
		const _made = (found as CFunction<Allocate>)(at, null);
	}
}
