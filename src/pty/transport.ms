export enum PtyError {
	OpenFailed,
	Closed,
	OutOfMemory,
	ResizeFailed,
	WaitFailed,
	Backlogged,
	OpenTableFull,
	OpenBlankCommand,
	OpenBadEnv,
	OpenForkFailed,
	OpenExecFailed,
	OpenThreadFailed,
}

export interface Pty {
	wait: (timeoutMs: int32) => Result<boolean, PtyError>;
	read: (ref buf: Vec<uint8>, n: int32) => Result<int32, PtyError>;
	write: (data: Readonly<Span<uint8>>) => Result<void, PtyError>;
	resize: (cols: int32, rows: int32, cellWidth: int32, cellHeight: int32) => Result<void, PtyError>;
	exitCode: () => int32 | null;
	exitSignal: () => int32;
	close: () => void;
	busy: () => boolean;
	foreground: () => string[];
	ownsScreen: boolean;
	takesReplies: boolean;
}
