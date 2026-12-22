import { ensureDir, readDir, realpath, removeAll, writeFile } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { Buffer } from "std/core/buffer";
import { IoError } from "std/io/errors";
import { System, machineSystem } from "msc/utils/system";
import { packagesBeside } from "../../config/packages";
import { API, METASCRIPT, NEON } from "../resources";
import { writeEntry } from "./guestEntry";
import { openViews, saveViews } from "./guestProgram";
import { serve } from "./serving";
import { UserViews, ViewSources } from "./userViews";

// Every file a build of views.ms reads, through the same guest a reload opens,
// so a bundle can carry exactly what its views need.
function filesRead(s: ViewSources): Result<string[], string> {
	const machine = machineSystem();
	const read: string[] = [];
	const recorded = (path: string, ok: boolean): void => {
		if (ok && !read.includes(path)) {
			read.push(path);
		}
	};
	const recording: System = {
		...machine,
		readFile: (path: string): Result<string, IoError> => {
			const got = machine.readFile(path);
			recorded(path, got.ok);
			return got;
		},
		readFileBytes: (path: string): Result<Buffer, IoError> => {
			const got = machine.readFileBytes(path);
			recorded(path, got.ok);
			return got;
		},
	};
	try packagesBeside(s.file, s.api);
	const entry = try writeEntry(s);
	serve(new UserViews(s));
	const _saved = try saveViews(try openViews(s, recording), entry);
	return Result.ok(read);
}

function everyModule(): string {
	const imports = readDir(API)
		.filter(
			(name: string): boolean => name.endsWith(".ms") && name != "build.ms",
		)
		.map((name: string, i: number): string => {
			const module = name.slice(0, name.length - 3);
			return `import * as m${i} from "haro/${module}";\n`;
		})
		.join("");
	return (
		`${imports}import { HaroViews } from "haro/views";\n` +
		"export const views: HaroViews = {};\n"
	);
}

function makeRule(files: string[]): string {
	const names = files.map((f: string): string => f.replaceAll(" ", "\\ "));
	return `views: ${names.join(" \\\n  ")}\n`;
}

// Writes, as a make rule, every file a views.ms that imports each haro module
// reads to build, so the app bundle carries exactly those; the probe project and
// the runtime's std, which a bundle carries whole, are left out.
export function writeViewFiles(out: string): Result<void, string> {
	const probe = join(tmpDir(), `haro-view-files-${Date.now()}`);
	if (!ensureDir(probe).ok) {
		return Result.err(`cannot create ${probe}`);
	}
	const file = `${probe}/views.ms`;
	if (!writeFile(file, everyModule()).ok) {
		return Result.err(`cannot write ${file}`);
	}
	const std = `${METASCRIPT}/std`;
	const inside = [probe, realpath(probe), std, realpath(std)];
	const read = filesRead({
		file,
		api: API,
		neon: NEON,
		metascript: METASCRIPT,
	});
	const _gone = removeAll(probe);
	const files = (try read).filter(
		(f: string): boolean =>
			!inside.some((dir: string): boolean => f.startsWith(`${dir}/`)),
	);
	if (!writeFile(out, makeRule(files)).ok) {
		return Result.err(`cannot write ${out}`);
	}
	return Result.ok(null);
}
