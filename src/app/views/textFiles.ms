import {
	ensureDir,
	exists,
	fileSize,
	readFile,
	remove,
	removeAll,
	rename,
	writeFile,
} from "std/fs";
import { cwd } from "std/process";

const TEXT_FILE_BYTES: int32 = 1024 * 1024;

export function readTextFor(path: string): Result<string | null, string> {
	if (!exists(path)) {
		return Result.ok(null);
	}
	if (fileSize(path) > TEXT_FILE_BYTES) {
		return Result.err(`${path} is larger than ${TEXT_FILE_BYTES} bytes`);
	}
	const read = readFile(path);
	if (!read.ok) {
		return Result.err(`${path} could not be read: ${read.error.toString()}`);
	}
	return Result.ok(read.value);
}

export struct WriteRequest {
	path: string;
	text: string;
	expected: string | null;
}

export function writeTextFor(request: WriteRequest): Result<void, string> {
	const path = request.path;
	const current = try readTextFor(path);
	if (request.expected === null && current !== null) {
		return Result.err(
			`${path} already exists; read it and pass what you read as expected`,
		);
	}
	if (request.expected !== null && current !== request.expected) {
		return Result.err(
			`${path} changed since it was read; read it again before writing`,
		);
	}
	const fresh = `${path}.haro-new`;
	const wrote = writeFile(fresh, request.text);
	if (!wrote.ok) {
		return Result.err(
			`${fresh} could not be written: ${wrote.error.toString()}`,
		);
	}
	const moved = rename(fresh, path);
	if (!moved.ok) {
		const _gone = remove(fresh);
		return Result.err(
			`${path} could not be replaced: ${moved.error.toString()}`,
		);
	}
	return Result.ok(null);
}

test "a text file reads as null when absent, writes only over what was read, and refuses a stale or blind write" {
	const dir = `${cwd()}/out/viewApi/files`;
	const _clean = removeAll(dir);
	assert ensureDir(dir).ok;
	const path = `${dir}/note.txt`;
	const absent = readTextFor(path);
	assert absent.ok && absent.value === null;
	assert writeTextFor({ path: path, text: "first", expected: null }).ok;
	const blind = writeTextFor({ path: path, text: "again", expected: null });
	assert !blind.ok && blind.error.includes("already exists"), blind.ok
		? "wrote"
		: blind.error;
	const stale = writeTextFor({
		path: path,
		text: "second",
		expected: "something else",
	});
	assert !stale.ok &&
		stale.error.includes("changed since it was read"), stale.ok
		? "wrote"
		: stale.error;
	assert writeTextFor({ path: path, text: "second", expected: "first" }).ok;
	const read = readTextFor(path);
	assert read.ok && read.value == "second" && !exists(`${path}.haro-new`);
}
