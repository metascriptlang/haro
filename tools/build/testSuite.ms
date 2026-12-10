import { BuildNode, LazyPath, Optimize, addFileInput, describe, step, test } from "std/build";
import { text } from "./git";

export interface TestSuite {
	description: string;
	files: LazyPath[];
	only: string[];
	inputs: LazyPath[];
	after: BuildNode[];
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

export function testSuite(s: TestSuite): BuildNode {
	const tests = s.files.filter((entry: LazyPath): boolean => chosen(s, entry)).map((entry: LazyPath): BuildNode => {
		const t = test({ entry, testsInDir: true, maxRss: s.maxRss, optimize: s.optimize });
		t.describe(`test ${entry.sub}`);
		for (const input of s.inputs) { t.addFileInput(input); }
		for (const node of s.after) { t.deps.push(node); }
		return t;
	});
	return step({ description: s.description, inputs: tests });
}
