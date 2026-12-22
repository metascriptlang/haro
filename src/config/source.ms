import { cwd } from "std/process";
import { tmpDir } from "std/os";
import {
	ensureDir,
	exists,
	mkdirExclusive,
	readFile,
	realpath,
	removeAll,
} from "std/fs";
import { resolve } from "std/fs/path";
import { decodeCache, encodeCache } from "./cache";
import { Config, defaults } from "./config";
import { evaluate } from "./evaluate";
import { Faces, installedFaces } from "./fonts";
import { Hooks } from "./hooks";
import { packagesBeside, writeAtomically } from "./packages";
import { parse } from "./parse";
import { cacheDir } from "./paths";
import { configStamp } from "./stamp";

export interface Loaded {
	config: Config;
	faces: Vec<Faces>;
	stamp: string;
	notice: string;
	hooks: Hooks | null;
}

export function empty(this typeof Loaded): Loaded {
	return { config: defaults(), faces: [], stamp: "", notice: "", hooks: null };
}

interface FontsFound {
	faces: Vec<Faces>;
	notice: string;
}

function fontsFound(families: Vec<string>): FontsFound {
	let faces: Vec<Faces> = [];
	let missing: string[] = [];
	for (const family of families) {
		const found = installedFaces(family);
		if (found.ok) {
			faces.push(found.value);
		} else {
			missing.push(found.error);
		}
	}
	const notice =
		missing.length == 0
			? ""
			: `${missing.join("; ")}, so the next font in line draws instead`;
	return { faces: faces, notice: notice };
}

export function checkConfig(
	path: string,
	api: string,
	metascript: string,
): Result<void, string> {
	if (!exists(path)) {
		return Result.err(`config does not exist: ${path}`);
	}
	const dir =
		`${tmpDir().replaceAll("\\", "/")}/haro-config-check-` +
		`${Date.now()}-${performance.now()}`;
	if (!mkdirExclusive(dir).ok) {
		return Result.err(`cannot create ${dir}`);
	}
	try {
		const scratch = realpath(dir);
		if (scratch == "") {
			return Result.err(`cannot resolve ${dir}`);
		}
		const evaluated = try evaluate(
			resolve(path, cwd()),
			scratch,
			api,
			metascript,
		);
		const _config = try parse(evaluated.json);
		return Result.ok(null);
	} finally {
		const _removed = removeAll(dir);
	}
}

export function load(
	path: string,
	api: string,
	metascript: string,
): Result<Loaded, string> {
	if (exists(path)) {
		try packagesBeside(path, api);
	}
	const stamp = try configStamp(path, api);
	if (stamp == "") {
		return Result.ok(Loaded.empty());
	}
	const dir = cacheDir();
	const cacheFile = `${dir}/config.cache`;
	const previous = readFile(cacheFile);
	if (previous.ok) {
		const hit = decodeCache(previous.value.split("\n"), stamp);
		if (hit !== null) {
			return Result.ok({
				config: hit.config,
				faces: hit.faces,
				stamp: stamp,
				notice: "",
				hooks: null,
			});
		}
	}
	if (!ensureDir(dir).ok) {
		return Result.err(`cannot create ${dir}`);
	}
	const evaluated = try evaluate(path, dir, api, metascript);
	const config = try parse(evaluated.json);
	const fonts = fontsFound(config.fontFamily);
	const cacheable = fonts.notice == "" && evaluated.hooks === null;
	const uncached =
		cacheable &&
		!writeAtomically(cacheFile, encodeCache(stamp, evaluated.json, fonts.faces))
			.ok;
	const notice = uncached
		? `cannot write ${cacheFile}, so the config is read again next start`
		: fonts.notice;
	return Result.ok({
		config: config,
		faces: fonts.faces,
		stamp: stamp,
		notice: notice,
		hooks: evaluated.hooks,
	});
}

test "a font family that is not installed is skipped with a notice naming it" {
	const found = fontsFound(["No Such Family Haro"]);
	assert found.faces.length == 0;
	assert found.notice.includes(`"No Such Family Haro"`);
	assert found.notice.endsWith("so the next font in line draws instead");
	assert fontsFound([]).notice == "";
}

when (windows) {
	test "the families that are installed still load beside one that is not" {
		const found = fontsFound(["No Such Family Haro", "segoe ui"]);
		assert found.faces.length == 1;
		assert found.faces[0].regular.toLowerCase().endsWith("/segoeui.ttf");
		assert found.notice.includes(`"No Such Family Haro"`);
	}
}
