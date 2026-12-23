import {
	ensureDir,
	exists,
	readDir,
	readFile,
	removeAll,
	writeFile,
} from "std/fs";
import { cwd, pid } from "std/process";
import { homeDir, tmpDir } from "std/os";
import { checkConfig } from "../source";

const API = `${cwd().replaceAll("\\", "/")}/assets/haro`;
const METASCRIPT = `${homeDir().replaceAll("\\", "/")}/.metascript`;
const HEAD = 'import { HaroConfig } from "haro";\n\n' +
	"export const config: HaroConfig = ";

function fixture(name: string): string {
	const dir = `${cwd().replaceAll("\\", "/")}/out/configCheck/${name}`;
	if (!ensureDir(dir).ok) { throw new Error(`cannot create ${dir}`); }
	return dir;
}

function scratchEntries(): string {
	return readDir(tmpDir()).filter(
		(name) => name.startsWith(`haro-config-check-${pid}-`),
	).sort().join("|");
}

test "checkConfig accepts typed config and normal package imports without changing the source or runner beside it" {
	const dir = fixture("typed");
	defer removeAll(dir);
	const path = `${dir}/config.ms`;
	const source = HEAD + '{ fontSize: 13, onKey: () => ({ handled: false }) };\n';
	assert writeFile(path, source).ok;
	assert writeFile(`${dir}/evaluate.ms`, "running window runner").ok;
	const scratch = scratchEntries();
	const checked = checkConfig(path, API, METASCRIPT);
	assert checked.ok, checked.ok ? "" : checked.error;
	const unchanged = readFile(path);
	assert unchanged.ok && unchanged.value == source;
	const runner = readFile(`${dir}/evaluate.ms`);
	assert runner.ok && runner.value == "running window runner";
	assert exists(`${dir}/build.ms`);
	assert scratchEntries() == scratch;
}

test "checkConfig returns runtime evaluation errors and semantic parse errors" {
	const dir = fixture("errors");
	defer removeAll(dir);
	const path = `${dir}/config.ms`;
	const scratch = scratchEntries();
	assert writeFile(path, 'throw new Error("config evaluation failed");\n' +
		HEAD + "{ fontSize: 13 };\n").ok;
	const runtime = checkConfig(path, API, METASCRIPT);
	assert !runtime.ok;
	if (!runtime.ok) {
		assert runtime.error.includes("config evaluation failed"), runtime.error;
	}
	assert writeFile(path, HEAD + "{ fontSize: -1 };\n").ok;
	const semantic = checkConfig(path, API, METASCRIPT);
	assert !semantic.ok;
	if (!semantic.ok) {
		assert semantic.error.includes("fontSize -1 must be from"), semantic.error;
	}
	assert scratchEntries() == scratch;
}

test "checkConfig refuses a missing explicit config and a missing std root" {
	const dir = fixture("missing");
	defer removeAll(dir);
	const path = `${dir}/config.ms`;
	assert !exists(path);
	const missing = checkConfig(path, API, METASCRIPT);
	assert !missing.ok;
	if (!missing.ok) { assert missing.error.includes(path), missing.error; }
	assert !exists(`${dir}/build.ms`);
	assert writeFile(path, HEAD + "{ fontSize: 13 };\n").ok;
	const scratch = scratchEntries();
	const noStd = checkConfig(path, API, `${dir}/noStd`);
	assert !noStd.ok;
	if (!noStd.ok) {
		assert noStd.error.includes(`${dir}/noStd/std/core/system/index.ms`),
			noStd.error;
	}
	assert scratchEntries() == scratch;
}

test "checkConfig freshly reads imported settings on every check" {
	const dir = fixture("fresh");
	defer removeAll(dir);
	const path = `${dir}/config.ms`;
	assert writeFile(path, 'import { size } from "./settings";\n' +
		HEAD + "{ fontSize: size };\n").ok;
	assert writeFile(`${dir}/settings.ms`, "export const size = 13;\n").ok;
	assert checkConfig(path, API, METASCRIPT).ok;
	assert writeFile(`${dir}/settings.ms`, "export const size = -1;\n").ok;
	const changed = checkConfig(path, API, METASCRIPT);
	assert !changed.ok;
	if (!changed.ok) { assert changed.error.includes("fontSize -1"), changed.error; }
	assert writeFile(`${dir}/settings.ms`, "export const size = 14;\n").ok;
	assert checkConfig(path, API, METASCRIPT).ok;
}
