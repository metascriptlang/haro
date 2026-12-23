import {
	BuildNode,
	Command,
	Executable,
	LazyPath,
	Optimize,
	addFileInput,
	describe,
	expectStdOutMatch,
	runArtifact,
	step,
	test,
	testExecutable,
} from "std/build";
import { dirname, join } from "std/fs/path";
import { text } from "./git";

// Files that `entry` imports share the binary linked from it and run one
// process each; every other test file links its own.
export interface SharedBinary {
	entry: LazyPath;
	maxRss: number;
}

export interface TestSuite {
	description: string;
	files: LazyPath[];
	only: string[];
	inputs: LazyPath[];
	after: BuildNode[];
	shared: SharedBinary[];
	maxRss: number;
	optimize: Optimize;
}

function holdsTests(file: string): boolean {
	return text(file).split("\n").some((line: string): boolean => line.trimStart().startsWith('test "'));
}

function chosen(s: TestSuite, entry: LazyPath): boolean {
	return !entry.sub.includes("/out/") && holdsTests(entry.resolved()) &&
		(s.only.length == 0 || s.only.some((t: string): boolean => entry.sub.endsWith(t)));
}

function importedBy(entry: LazyPath): string[] {
	const dir = dirname(entry.resolved());
	return text(entry.resolved()).split("\n")
		.filter((line: string): boolean => line.startsWith('import ".'))
		.map((line: string): string => `${join(dir, line.split('"')[1])}.ms`);
}

function sharedBinary(s: TestSuite, one: SharedBinary): Executable {
	const binary = testExecutable({
		entry: one.entry,
		optimize: s.optimize,
		maxRss: one.maxRss,
		args: ["--tests-isolated", "--lto=off"],
	});
	for (const node of s.after) { binary.deps.push(node); }
	return binary;
}

// The binary passes when it knows no file by that name, so its line for the
// file is what says that the tests ran.
function oneFile(binary: Executable, file: string): Command {
	const run = runArtifact(binary, [`--module=${file}`], { expectExitCode: 0 });
	run.expectStdOutMatch(file);
	return run;
}

export function testSuite(s: TestSuite): BuildNode {
	const binaries = new Map<string, Executable>();
	for (const one of s.shared) {
		const binary = sharedBinary(s, one);
		for (const file of importedBy(one.entry)) { binaries.set(file, binary); }
	}
	const tests = s.files.filter((entry: LazyPath): boolean => chosen(s, entry)).map((entry: LazyPath): BuildNode => {
		const file = entry.resolved();
		const binary = binaries.get(file);
		const t = binary !== null ? oneFile(binary, file)
			: test({
				entry,
				testsInDir: true,
				maxRss: s.maxRss,
				optimize: s.optimize,
				args: ["--lto=off"],
			});
		t.describe(`test ${entry.sub}`);
		for (const input of s.inputs) { t.addFileInput(input); }
		for (const node of s.after) { t.deps.push(node); }
		return t;
	});
	return step({ description: s.description, inputs: tests });
}
