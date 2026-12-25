import { Optimize, option, resolved, standardOptimizeOption } from "std/build";
import { headCommit } from "./git";
import { repoPath } from "./repo";

const RELEASE = "0.1.7";

export const optimize = standardOptimizeOption();
export const shipped = option("optimize", "Debug, ReleaseSafe or ReleaseFast; the window, the server and the gate's tests default to ReleaseSafe") == null
	? Optimize.ReleaseSafe : optimize;
export const version = option("version", "the build a window and its server share", headCommit(repoPath(".").resolved()));
export const defines = [`haroBuild=${version}`, `haroRelease=${RELEASE}`];
