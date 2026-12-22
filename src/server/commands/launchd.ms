import { appendFile } from "std/fs";
import { execPath } from "std/process";
import { Invocation, runArgs } from "../cli";
import { launchThroughLaunchd } from "../launchd/launch";
import { logged } from "./stateLog";

export async function throughLaunchd(
	inv: Invocation,
	log: string,
): Promise<boolean> {
	const via = await launchThroughLaunchd(execPath, runArgs(inv), log, logged);
	if (!via.ok) {
		const reason = "haro server: launchd startup failed; starting directly " +
			`(may end with the launching app): ${via.error}`;
		logged(reason);
		const _noted = appendFile(log, `${reason}\n`);
	}
	return via.ok;
}
