import { Pty, PtyError } from "./transport";

export struct Replay { bytes: Vec<uint8>; }

export function ofText(this typeof Replay, text: string): Replay {
	return { bytes: [...text.asBytes()] };
}

export function toPty(this r: Replay): Pty {
	const bytes = r.bytes;
	const total = bytes.length as int32;
	let at = 0;
	let closed = false;
	return {
		wait: (timeoutMs: int32): Result<boolean, PtyError> => {
			if (closed) { return Result.err(PtyError.Closed); }
			return Result.ok(true);
		},
		read: (ref buf: Vec<uint8>, n: int32): Result<int32, PtyError> => {
			if (closed || at >= total) { return Result.err(PtyError.Closed); }
			const count = Math.min(total - at, n);
			for (let i = 0; i < count; i++) { buf[i] = bytes[at + i]; }
			at += count;
			return Result.ok(count);
		},
		write: (data: Readonly<Span<uint8>>): Result<void, PtyError> => {
			if (closed) { return Result.err(PtyError.Closed); }
			return Result.ok(null);
		},
		resize: (
			cols: int32,
			rows: int32,
			cellWidth: int32,
			cellHeight: int32,
		): Result<void, PtyError> => {
			if (closed) { return Result.err(PtyError.Closed); }
			return Result.ok(null);
		},
		exitCode: (): int32 | null => { return at >= total ? 0 : null; },
		exitSignal: (): int32 => { return 0; },
		close: (): void => { closed = true; },
		busy: (): boolean => { return false; },
		foreground: (): string[] => { return []; },
		ownsScreen: false,
		takesReplies: true,
	};
}
