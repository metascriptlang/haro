@include("./nativePty.h");
when (windows) {
	@compile("./conpty.c");
} else {
	@compile("./posixPty.c");
}
when (linux) {
	@passL("-lutil");
}

export extern function ptyOpen(
	commandLine: cstring,
	cwd: cstring,
	env: Readonly<Span<uint8>>,
	cols: int32,
	rows: int32,
	widthPx: int32,
	heightPx: int32,
): int32;
export extern function ptyRead(id: int32, buf: Span<uint8>): int64;
export extern function ptyWrite(
	id: int32,
	data: Readonly<Span<uint8>>,
): int64;
export extern function ptyEnviron(): Ptr<Ptr<char>>;

when (windows) {
	export extern function ptyTreeNames(id: int32, buf: Span<uint8>): int64;
	export extern function ptyJobPids(id: int32, pids: Span<uint32>): int64;
}
