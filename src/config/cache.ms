import { ensureDir, exists, remove, writeFile } from "std/fs";
import { cwd } from "std/process";
import { Config } from "./config";
import { Faces } from "./fonts";
import { parse } from "./parse";

export interface Cached {
	config: Config;
	faces: Vec<Faces>;
}

const LINES_PER_FAMILY = 4;

export function encodeCache(
	stamp: string,
	json: string,
	faces: Vec<Faces>,
): string {
	let lines = [stamp, json];
	for (const f of faces) {
		for (const path of [
			f.regular,
			f.bold ?? "",
			f.italic ?? "",
			f.boldItalic ?? "",
		]) {
			lines.push(path);
		}
	}
	return lines.join("\n");
}

function pathOrNull(line: string): string | null {
	return line == "" ? null : line;
}

export function decodeCache(lines: string[], stamp: string): Cached | null {
	if (lines.length < 2 || lines[0] != stamp) {
		return null;
	}
	const c = parse(lines[1]);
	if (!c.ok) {
		return null;
	}
	const families = c.value.fontFamily.length;
	if (lines.length != 2 + families * LINES_PER_FAMILY) {
		return null;
	}
	let faces: Vec<Faces> = [];
	for (let at = 2; at < lines.length; at += LINES_PER_FAMILY) {
		for (let k = at; k < at + LINES_PER_FAMILY; k++) {
			if (lines[k] != "" && !exists(lines[k])) {
				return null;
			}
		}
		faces.push({
			regular: lines[at],
			bold: pathOrNull(lines[at + 1]),
			italic: pathOrNull(lines[at + 2]),
			boldItalic: pathOrNull(lines[at + 3]),
		});
	}
	return { config: c.value, faces };
}

test "a cached record gives back each family's faces in order, and not once a face file is gone" {
	const dir = `${cwd()}/out/cachedFaces`;
	assert ensureDir(dir).ok;
	const names = ["a.otf", "ai.otf", "b.otf", "bb.otf", "bbi.otf"];
	for (const name of names) {
		assert writeFile(`${dir}/${name}`, "x").ok;
	}
	const json = '{"fontFamily":["A","B"]}';
	const faces: Vec<Faces> = [
		{
			regular: `${dir}/a.otf`,
			bold: null,
			italic: `${dir}/ai.otf`,
			boldItalic: null,
		},
		{
			regular: `${dir}/b.otf`,
			bold: `${dir}/bb.otf`,
			italic: null,
			boldItalic: `${dir}/bbi.otf`,
		},
	];
	const hit = decodeCache(encodeCache("s1", json, faces).split("\n"), "s1");
	assert hit !== null;
	if (hit !== null) {
		assert hit.faces.length == 2;
		assert hit.faces[0].italic == `${dir}/ai.otf`;
		assert hit.faces[0].bold === null;
		assert hit.faces[1].boldItalic == `${dir}/bbi.otf`;
	}
	assert decodeCache(encodeCache("s1", json, faces).split("\n"), "s2") === null;
	assert decodeCache(encodeCache("s1", json, [faces[0]]).split("\n"), "s1") ===
		null;
	assert remove(`${dir}/bbi.otf`).ok;
	assert decodeCache(encodeCache("s1", json, faces).split("\n"), "s1") === null;
}
