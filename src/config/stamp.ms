import {
	changeStamp,
	ensureDir,
	exists,
	readDir,
	readFile,
	writeFile,
} from "std/fs";
import { basename, dirname } from "std/fs/path";
import { hash } from "std/hash";
import { cwd } from "std/process";
import { packagesBeside, writtenByHaro } from "./packages";

const MAX_STAMP_DEPTH = 4;

function stampOf(file: string): Result<string, string> {
	const stamp = changeStamp(file);
	if (stamp == "") {
		return Result.err(`cannot read the state of ${file}`);
	}
	return Result.ok(stamp);
}

function stampBesideConfig(file: string): Result<string, string> {
	if (basename(file) == "build.ms") {
		const read = readFile(file);
		if (read.ok && writtenByHaro(read.value)) {
			return Result.ok("written by Haro");
		}
	}
	return stampOf(file);
}

function contentStampOf(file: string): Result<string, string> {
	const read = readFile(file);
	if (!read.ok) {
		return Result.err(`cannot read ${file}`);
	}
	return Result.ok(`${read.value.length}:${hash(read.value)}`);
}

function stampsUnder(
	dir: string,
	depth: int32,
	stampFile: (file: string) => Result<string, string>,
	ref stamps: Vec<string>,
): Result<void, string> {
	for (const entry of readDir(dir)) {
		if (!entry.endsWith("/")) {
			if (entry.endsWith(".ms")) {
				stamps.push(try stampFile(`${dir}/${entry}`));
			}
		} else if (depth < MAX_STAMP_DEPTH) {
			try stampsUnder(
				`${dir}/${entry.slice(0, entry.length - 1)}`,
				depth + 1,
				stampFile,
				stamps,
			);
		}
	}
	return Result.ok(null);
}

export function configStamp(path: string, api: string): Result<string, string> {
	if (!exists(path)) {
		return Result.ok("");
	}
	let stamps: Vec<string> = [try stampOf(path)];
	try stampsUnder(dirname(path), 0, stampBesideConfig, stamps);
	try stampsUnder(api, 0, contentStampOf, stamps);
	return Result.ok(stamps.join("|"));
}

test "the config stamp changes with a file beside the config or the haro package, and is empty for no config" {
	const dir = `${cwd()}/out/stampConfig`;
	const api = `${dir}/api`;
	assert ensureDir(`${dir}/lib`).ok && ensureDir(api).ok;
	const path = `${dir}/config.ms`;
	assert writeFile(path, "export const config = {};\n").ok;
	assert writeFile(`${dir}/lib/theme.ms`, "export const a = 1;\n").ok;
	assert writeFile(`${api}/index.ms`, "export const v = 1;\n").ok;
	const first = configStamp(path, api);
	assert first.ok && first.value != "";
	const again = configStamp(path, api);
	assert again.ok && again.value == first.value;
	assert writeFile(`${dir}/lib/theme.ms`, "export const a = 22;\n").ok;
	const imported = configStamp(path, api);
	assert imported.ok && imported.value != first.value;
	assert writeFile(`${api}/index.ms`, "export const v = 22;\n").ok;
	const bundled = configStamp(path, api);
	assert bundled.ok && bundled.value != imported.value;
	const none = configStamp(`${dir}/nothing.ms`, api);
	assert none.ok && none.value == "";
}

test "the window's and the server's copies of the haro package give one config stamp, so they share one cache" {
	const dir = `${cwd()}/out/stampCopies`;
	const windowApi = `${dir}/window/haro`;
	const serverApi = `${dir}/server/haro`;
	assert ensureDir(windowApi).ok && ensureDir(serverApi).ok;
	const path = `${dir}/config.ms`;
	assert writeFile(path, "export const config = {};\n").ok;
	assert writeFile(`${windowApi}/index.ms`, "export const v = 1;\n").ok;
	assert writeFile(`${serverApi}/index.ms`, "export const v = 1;\n").ok;
	assert packagesBeside(path, windowApi).ok;
	const window = configStamp(path, windowApi);
	assert packagesBeside(path, serverApi).ok;
	const server = configStamp(path, serverApi);
	assert window.ok && server.ok && window.value == server.value;
	assert writeFile(`${serverApi}/index.ms`, "export const v = 2;\n").ok;
	const changed = configStamp(path, serverApi);
	assert changed.ok && changed.value != window.value;
	const mine = `const config = { deps: { "haro": "file:/mine", "x": "file:/x" } };\nexport default config;\n`;
	assert writeFile(`${dir}/build.ms`, mine).ok;
	const person = configStamp(path, serverApi);
	assert person.ok && person.value != changed.value;
}
