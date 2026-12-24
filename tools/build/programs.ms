import { Executable, Optimize, addArtifactArg, executable, runArtifact } from "std/build";
import { vt } from "./ghostty";
import { defines, optimize, shipped, version } from "./release";
import { repoPath } from "./repo";
import { mscBuild } from "./toolchain";

export function haroProgram(entry: string, mode: Optimize, extra: string[] = []): Executable {
	const program = executable({ entry: repoPath(entry), optimize: mode, defines: [...defines, ...extra] });
	program.deps.push(vt);
	return program;
}

export const server = haroProgram("src/server/haroServer.ms", shipped);
export const window = haroProgram("src/app/haro.ms", shipped);

export const serverCheck = runArtifact(haroProgram("src/server/serverCheck.ms", optimize), [], {
	description: "drive the built haro-server end to end",
	expectExitCode: 0,
});
serverCheck.addArtifactArg(server);

export const bench = runArtifact(haroProgram("bench/serverPath.ms", Optimize.ReleaseSafe), [], {
	env: { BENCH_COMMIT: version, BENCH_MSC: mscBuild },
	description: "bench/serverPath.ms",
});
