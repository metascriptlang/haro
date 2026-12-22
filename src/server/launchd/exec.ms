when (macos) {
	@include("./macDetach.h");
	@compile("./macDetach.c");

	extern function haroExecDisclaimed(args: Readonly<Span<uint8>>): int32;
	extern function haroDetachExec(args: Readonly<Span<uint8>>): int32;

	function argBlock(args: string[]): Vec<uint8> {
		let block: Vec<uint8> = [];
		for (const a of args) { block = [...block, ...a.asBytes(), 0]; }
		return block;
	}

	export function detachExec(args: string[]): int32 {
		return haroDetachExec(argBlock(args));
	}

	export function execDisclaimed(args: string[]): int32 {
		return haroExecDisclaimed(argBlock(args));
	}
}
