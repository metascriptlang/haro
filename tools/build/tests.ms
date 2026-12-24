import { Arg, BuildNode, LazyPath, fail, option } from "std/build";
import { vt } from "./ghostty";
import { hostOs } from "./host";
import { haroProgram, server } from "./programs";
import { optimize, shipped } from "./release";
import { repoGlob, repoPath } from "./repo";
import { chosenTests, filesEmbeddingMsc } from "./testFiles";
import { testSuite } from "./testSuite";

const names = option("tests", "only these test files, one -Dtests= each (the gate runs every one by default)", [] as string[]);
const installTest = repoPath("fixtures/serverInstall/processTest.ms");
const sources = [...repoGlob("src/**/*.ms"), ...repoGlob("bench/**/*.ms")]
	.filter((f: LazyPath): boolean => !f.sub.includes("/out/"));
const embedMsc = filesEmbeddingMsc(sources);

function suite(description: string, files: LazyPath[], env: Record<string, Arg>): BuildNode {
	return testSuite({
		description,
		files,
		env,
		embedsMsc: (file: string): boolean => embedMsc.has(file),
		inputs: [repoPath("assets"), repoPath("fixtures")],
		after: [vt],
		optimize: shipped,
	});
}

function installSuite(): BuildNode {
	const candidate = (variant: string): Arg =>
		haroProgram("fixtures/serverInstall/candidate.ms", optimize, [`installVariant=${variant}`]);
	return suite("install the server through the CLI and local caller", [installTest], {
		HARO_INSTALL_CLI: server,
		HARO_INSTALL_CANDIDATE_A: candidate("A"),
		HARO_INSTALL_CANDIDATE_B: candidate("B"),
		HARO_INSTALL_LOCAL: haroProgram("fixtures/serverInstall/local.ms", optimize),
	});
}

const unix = hostOs != "windows";
export const serverInstallCheck = unix ? installSuite() : fail("serverInstallCheck requires a Unix server");

const chosen = chosenTests(unix ? [...sources, installTest] : sources, names);
export const gate = suite("every test of Haro", chosen.filter((f: LazyPath): boolean => f.sub != installTest.sub), {});
if (chosen.some((f: LazyPath): boolean => f.sub == installTest.sub)) { gate.deps.push(serverInstallCheck); }
