import {
	ensureDir, readDir, readFile, remove, rename, writeFile,
} from "std/fs";
import { cwd } from "std/process";
import { dirname } from "std/fs/path";

export function packagesOf(api: string): string {
	return `const config = { deps: { "haro": ${JSON.stringify(`file:${api}`)} } };\n` +
		"export default config;\n";
}

export function writeAtomically(path: string, content: string): Result<void, string> {
	const temp = `${path}.${Date.now()}.${performance.now()}.tmp`;
	if (!writeFile(temp, content).ok) { return Result.err(`cannot write ${path}`); }
	if (!rename(temp, path).ok) {
		const _abandoned = remove(temp);
		return Result.err(`cannot write ${path}`);
	}
	return Result.ok(null);
}

export function writtenByHaro(text: string): boolean {
	const head = `const config = { deps: { "haro": "file:`;
	const tail = `" } };\nexport default config;\n`;
	return text.startsWith(head) && text.endsWith(tail) &&
		!text.slice(head.length, text.length - tail.length).includes("\"");
}

// The build.ms beside the config names the haro package of the Haro that runs, so config.ms and views.ms
// import that Haro's API; a build.ms Haro wrote for another copy is pointed at this one, and one the person
// wrote stays as it is.
export function packagesBeside(path: string, api: string): Result<void, string> {
	const beside = `${dirname(path)}/build.ms`;
	const wanted = packagesOf(api);
	const was = readFile(beside);
	if (!was.ok || (was.value != wanted && writtenByHaro(was.value))) {
		try writeAtomically(beside, wanted);
	}
	return Result.ok(null);
}

function textOf(path: string): string {
	const read = readFile(path);
	return read.ok ? read.value : "";
}

test "build.ms beside the config follows the running Haro's package, and one the person wrote is kept" {
	const dir = `${cwd()}/out/packagesBeside`;
	assert ensureDir(dir).ok;
	const config = `${dir}/config.ms`;
	const beside = `${dir}/build.ms`;
	const _gone = remove(beside);
	assert packagesBeside(config, "/haro/now").ok;
	assert textOf(beside) == packagesOf("/haro/now");
	assert writeFile(beside, packagesOf("/Applications/Old.app/assets/haro")).ok;
	assert packagesBeside(config, "/haro/now").ok;
	assert textOf(beside) == packagesOf("/haro/now");
	const mine = `const config = { deps: { "haro": "file:/mine", "x": "file:/x" } };\nexport default config;\n`;
	assert writeFile(beside, mine).ok;
	assert packagesBeside(config, "/haro/now").ok;
	assert textOf(beside) == mine;
}

test "a file is written whole under its name, with no temporary file left beside it" {
	const dir = `${cwd()}/out/atomicWrite`;
	assert ensureDir(dir).ok;
	assert writeFile(`${dir}/f.txt`, "old").ok;
	assert writeAtomically(`${dir}/f.txt`, "new").ok;
	const read = readFile(`${dir}/f.txt`);
	assert read.ok && read.value == "new";
	assert readDir(dir).length == 1;
	assert !writeAtomically(`${dir}/missing/f.txt`, "x").ok;
}
