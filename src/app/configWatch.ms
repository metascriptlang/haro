import { ensureDir, isDir, realpath, writeFile } from "std/fs";
import { Config, StartKind, defaults } from "../config/config";
import { Loaded, checkConfig, empty, load } from "../config/source";
import { configStamp } from "../config/stamp";
import { resourcePath } from "../../../ion/src/index";
import { cwd } from "std/process";
import { homeDir } from "std/os";
import { dirname } from "std/fs/path";
import { nextChanges, watch } from "std/fs/watch";

const ASSETS = resourcePath() == ""
	? `${cwd().replaceAll("\\", "/")}/assets`
	: `${resourcePath().replaceAll("\\", "/")}/assets`;
export const API = resourcePath() == ""
	? `${ASSETS}/haro`
	: `${resourcePath().replaceAll("\\", "/")}/haro/assets/haro`;
export const METASCRIPT = resourcePath() == ""
	? `${homeDir().replaceAll("\\", "/")}/.metascript`
	: `${resourcePath().replaceAll("\\", "/")}/metascript`;

export const NEON = resourcePath() == ""
	? realpath(`${cwd()}/../neon`).replaceAll("\\", "/")
	: `${resourcePath().replaceAll("\\", "/")}/neon`;

export interface ConfigWatch {
	file: string;
	loaded: Loaded;
	error: string;
}

export function forFile(this typeof ConfigWatch, file: string): ConfigWatch {
	return { file: file, loaded: Loaded.empty(), error: "" };
}

export function check(this w: ConfigWatch): Result<void, string> {
	return checkConfig(w.file, API, METASCRIPT);
}

function reload(this w: ConfigWatch): Result<Config, string> {
	const got = try load(w.file, API, METASCRIPT);
	w.loaded = got;
	return Result.ok(got.config);
}

export function readConfig(this w: ConfigWatch): void {
	const got = w.reload();
	if (got.ok) {
		w.error = w.loaded.notice;
		return;
	}
	w.error = got.error;
	w.loaded.stamp = w.stampNow();
}

function stampNow(this w: ConfigWatch): string {
	return stampText(configStamp(w.file, API));
}

function stampText(read: Result<string, string>): string {
	return read.ok ? read.value : `unreadable: ${read.error}`;
}

function poll(this w: ConfigWatch, handler: (c: Config | null, error: string) => void, force: boolean = false): void {
	const read = configStamp(w.file, API);
	const stamp = stampText(read);
	if (!force && stamp == w.loaded.stamp) { return; }
	if (!read.ok) {
		w.loaded.stamp = stamp;
		handler(null, read.error);
		return;
	}
	if (stamp == "") {
		w.loaded.stamp = stamp;
		handler(null, `${w.file} is gone; the last config it gave stays`);
		return;
	}
	w.reloadWith(stamp, handler);
}

function reloadWith(this w: ConfigWatch, stamp: string, handler: (c: Config | null, error: string) => void): void {
	const got = w.reload();
	if (got.ok) {
		handler(got.value, w.loaded.notice);
	} else {
		w.loaded.stamp = stamp;
		handler(null, got.error);
	}
}

export function reloadNow(this w: ConfigWatch, handler: (c: Config | null, error: string) => void): void {
	w.poll(handler, true);
}

export function startIn(this w: ConfigWatch, probableCli: boolean, home: string): string | null {
	const dir = w.loaded.config.startDirectory(probableCli, home);
	if (dir === null || isDir(dir)) { return dir; }
	const skipped = `workingDirectory ${dir} does not exist, so the shell starts where Haro was started`;
	w.error = w.error == "" ? skipped : `${w.error}; ${skipped}`;
	return null;
}

export function shellScripts(this w: ConfigWatch): string | null {
	return w.loaded.config.shellIntegration ? `${ASSETS}/shell` : null;
}

export async function watchConfig(
	this w: ConfigWatch,
	handler: (c: Config | null, error: string) => void,
): Promise<void> {
	const dir = dirname(w.file);
	const opened = watch(dir, true);
	if (!opened.ok) {
		handler(null, `cannot watch ${dir} for config edits: ${opened.error.toString()}`);
		return;
	}
	while (true) {
		const changes = await nextChanges(opened.value);
		if (changes.ended) {
			handler(null, `the watch on ${dir} ended, so config edits apply after a restart`);
			return;
		}
		w.pollReporting(handler);
	}
}

function pollReporting(this w: ConfigWatch, handler: (c: Config | null, error: string) => void): void {
	try {
		w.poll(handler);
	} catch (e) {
		w.loaded.stamp = w.stampNow();
		handler(null, `config reload failed: ${e}`);
	}
}

test "a start directory that does not exist is skipped and said, and one that exists is kept" {
	const w = ConfigWatch.forFile("/no/such/haro/config.ms");
	w.loaded = { config: { ...defaults(), workingDirectory: { kind: StartKind.Path, path: "/no/such/haro/dir" } }, faces: [], stamp: "", notice: "" };
	assert w.startIn(true, "/home/me") === null;
	assert w.error == "workingDirectory /no/such/haro/dir does not exist, so the shell starts where Haro was started";
	const here = cwd();
	w.loaded.config.workingDirectory = { kind: StartKind.Path, path: here };
	w.error = "";
	assert w.startIn(true, "/home/me") == here;
	assert w.error == "";
}

test "a config file that disappears keeps the last config and says so once" {
	const w = ConfigWatch.forFile("/no/such/haro/config.ms");
	w.loaded = { config: { ...defaults(), fontSize: 20 }, faces: [], stamp: "seen", notice: "" };
	let calls = 0;
	let said = "";
	const handler = (c: Config | null, error: string): void => {
		calls++;
		assert c === null;
		said = error;
	};
	w.poll(handler);
	assert calls == 1;
	assert said.includes("is gone");
	assert w.loaded.config.fontSize == 20;
	w.poll(handler);
	assert calls == 1;
}

test "a changed config file is handed over, and one with an error keeps the last config until it is fixed" {
	const dir = `${cwd()}/out/watchedConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const head = `import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = `;
	assert writeFile(path, `${head}{ fontSize: 13 };\n`).ok;
	const w = ConfigWatch.forFile(path);
	w.readConfig();
	assert w.error == "";
	assert w.loaded.config.fontSize == 13;
	let calls = 0;
	let handed: Config | null = null;
	let said = "";
	const handler = (c: Config | null, error: string): void => {
		calls++;
		handed = c;
		said = error;
	};
	w.poll(handler);
	assert calls == 0;
	assert writeFile(path, `${head}{ fontSize: 150 };\n`).ok;
	w.poll(handler);
	assert calls == 1;
	const changed = handed;
	assert changed !== null;
	if (changed !== null) { assert changed.fontSize == 150; }
	assert writeFile(path, `${head}{ fontSiz: 13 };\n`).ok;
	w.poll(handler);
	assert calls == 2;
	assert handed === null;
	assert said.includes("fontSiz");
	assert w.loaded.config.fontSize == 150;
	w.poll(handler);
	assert calls == 2;
	assert writeFile(path, `${head}{ fontSize: 21 };\n`).ok;
	w.poll(handler);
	assert calls == 3;
	const fixed = handed;
	assert fixed !== null;
	if (fixed !== null) { assert fixed.fontSize == 21; }
}

test "an edit to a watched config folder is handed over without a poll" {
	const dir = `${cwd()}/out/eventConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const head = `import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = `;
	assert writeFile(path, `${head}{ fontSize: 13 };\n`).ok;
	const w = ConfigWatch.forFile(path);
	const loadStart = performance.now();
	w.readConfig();
	const loadMs = performance.now() - loadStart;
	assert w.error == "";
	let handed: int32 = 0;
	let at = 0.0;
	const _watching = w.watchConfig((c: Config | null, error: string): void => {
		if (c !== null) { handed = c.fontSize as int32; at = performance.now(); }
	});
	const wrote = performance.now();
	assert writeFile(path, `${head}{ fontSize: 17 };\n`).ok;
	const deadline = wrote + 60000.0;
	while (handed != 17 && performance.now() < deadline) {
		await new Promise<void>((done: () => void): void => { setTimeout(done, 10); });
	}
	assert handed == 17, `no edit handed over within 60 s (last ${handed})`;
	console.log(`config watch: edit handed over ${Math.round(at - wrote)} ms after the write; ` +
		`one config load takes ${Math.round(loadMs)} ms`);
}

test "a reload now hands the file over although its stamp has not changed" {
	const dir = `${cwd()}/out/reloadedConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const head = `import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = `;
	assert writeFile(path, `${head}{ fontSize: 14 };\n`).ok;
	const w = ConfigWatch.forFile(path);
	w.readConfig();
	let calls = 0;
	let size: float64 = 0;
	const handler = (c: Config | null, error: string): void => {
		calls++;
		if (c !== null) { size = c.fontSize; }
	};
	w.poll(handler);
	assert calls == 0;
	w.reloadNow(handler);
	assert calls == 1;
	assert size == 14;
}

test "a poll that throws is reported and the next change is still seen" {
	const dir = `${cwd()}/out/throwingConfig`;
	assert ensureDir(dir).ok;
	const path = `${dir}/config.ms`;
	const head = `import { HaroConfig } from "haro";\n\nexport const config: HaroConfig = `;
	assert writeFile(path, `${head}{ fontSize: 13 };\n`).ok;
	const w = ConfigWatch.forFile(path);
	w.readConfig();
	let throwNext = true;
	let size: float64 = 0;
	let said = "";
	const handler = (c: Config | null, error: string): void => {
		if (throwNext) {
			throwNext = false;
			throw new Error("apply failed");
		}
		if (c !== null) { size = c.fontSize; } else { said = error; }
	};
	assert writeFile(path, `${head}{ fontSize: 15 };\n`).ok;
	w.pollReporting(handler);
	assert said.includes("apply failed"), said;
	assert writeFile(path, `${head}{ fontSize: 16 };\n`).ok;
	w.pollReporting(handler);
	assert size == 16;
}

test "a reload now on a missing config keeps the last config and says so, as the poll does" {
	const w = ConfigWatch.forFile("/no/such/haro/config.ms");
	w.loaded = { config: { ...defaults(), fontSize: 20 }, faces: [], stamp: "seen", notice: "" };
	let calls = 0;
	let said = "";
	w.reloadNow((c: Config | null, error: string): void => {
		calls++;
		assert c === null;
		said = error;
	});
	assert calls == 1;
	assert said.includes("is gone"), said;
	assert w.loaded.config.fontSize == 20;
}
