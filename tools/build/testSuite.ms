import {
	Arg, BuildNode, Command, Executable, LazyPath, Optimize, addBytesToSource, addFileInput, describe, expectStdOutMatch, resolved,
	runArtifact, setEnvironmentVariable, step, testExecutable, updateSourceFiles,
} from "std/build";
import { sha256 } from "std/crypto/sha256";
import { exists } from "std/fs";
import { dirname, join } from "std/fs/path";
import { repoPath } from "./repo";

export interface TestSuite {
	description: string;
	files: LazyPath[];
	embedsMsc: (file: string) => boolean;
	env: Record<string, Arg>;
	inputs: LazyPath[];
	after: BuildNode[];
	optimize: Optimize;
}

interface Group {
	packageDir: string;
	embedsMsc: boolean;
	files: LazyPath[];
}

const MAX_RSS = 6e9;
const MSC_MAX_RSS = 1.4e10;

function packageOf(dir: string): string {
	return dir == "." || exists(repoPath(`${dir}/build.ms`).resolved()) ? dir : packageOf(dirname(dir));
}

function grouped(s: TestSuite): Group[] {
	const groups: Group[] = [];
	for (const file of s.files) {
		const packageDir = packageOf(dirname(file.sub));
		const embedsMsc = s.embedsMsc(file.resolved());
		const known = groups.find((g: Group): boolean => g.packageDir == packageDir && g.embedsMsc == embedsMsc) ?? null;
		if (known === null) { groups.push({ packageDir, embedsMsc, files: [file] }); } else { known.files.push(file); }
	}
	return groups;
}

// msc keeps only the tests of the package that the entry lies in, so the module
// that imports a group's files is written into its package and not into the
// build store.
function linked(s: TestSuite, g: Group): Executable {
	const above = g.packageDir == "." ? 0 : g.packageDir.length + 1;
	const imports = g.files.map((f: LazyPath): string => `import "../../${f.sub.slice(above, f.sub.length - 3)}";\n`).join("");
	const name = `${g.embedsMsc ? "msc" : "plain"}-${sha256(imports.asBytes()).toHex().slice(0, 12)}`;
	const entry = repoPath(join(g.packageDir, `out/tests/${name}.ms`));
	const written = updateSourceFiles();
	written.addBytesToSource(imports, entry);
	const binary = testExecutable({
		entry,
		optimize: s.optimize,
		maxRss: g.embedsMsc ? MSC_MAX_RSS : MAX_RSS,
		args: ["--tests-isolated", "--lto=off"],
	});
	for (const node of [written, ...s.after]) { binary.deps.push(node); }
	return binary;
}

// The binary passes when it knows no file by that name, so its line for the
// file is what says that the tests ran.
function ran(s: TestSuite, binary: Executable, entry: LazyPath): Command {
	const file = entry.resolved();
	const run = runArtifact(binary, [`--module=${file}`], { env: s.env, inputs: s.inputs, expectExitCode: 0, description: `test ${entry.sub}` });
	run.expectStdOutMatch(file);
	return run;
}

export function testSuite(s: TestSuite): BuildNode {
	const inputs = grouped(s).flatMap((g: Group): BuildNode[] => {
		const binary = linked(s, g);
		return g.files.map((f: LazyPath): BuildNode => ran(s, binary, f));
	});
	return step({ description: s.description, inputs });
}
