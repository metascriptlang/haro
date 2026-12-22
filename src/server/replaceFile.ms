import { ensureDir, rename, writeFileBytes } from "std/fs";
import { dirname } from "std/fs/path";

// The new text is complete before it takes the path, so a crash midway leaves
// the old file.
export function replaceFile(
	path: string,
	bytes: Readonly<Span<uint8>>,
): Result<void, string> {
	const dir = dirname(path);
	const made = ensureDir(dir);
	if (!made.ok) {
		return Result.err(`${dir} could not be made: ${made.error.toString()}`);
	}
	const fresh = `${path}.new`;
	const wrote = writeFileBytes(fresh, bytes);
	if (!wrote.ok) {
		return Result.err(
			`${fresh} could not be written: ${wrote.error.toString()}`,
		);
	}
	const moved = rename(fresh, path);
	if (!moved.ok) {
		return Result.err(
			`${path} could not be replaced: ${moved.error.toString()}`,
		);
	}
	return Result.ok(null);
}
