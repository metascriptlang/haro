import { resolve } from "std/fs/path";
import { cwd } from "std/process";
import { run } from "../../client/serverProcess";
import { answersVersion } from "../../client/serverVersion";
import { Invocation } from "../cli";
import { say } from "./stateLog";

when (macos) {
	import {
		installMacosBundle as installImage,
	} from "../../client/serverInstall";
} else when (windows) {
	import {
		installWindowsServer as installImage,
	} from "../../client/serverInstall";
} else {
	import {
		installPlainServer as installImage,
	} from "../../client/serverInstall";
}

async function answersItsVersion(exe: string): Promise<boolean> {
	const ran = await run([exe, "version"]);
	return ran.ok && ran.value.code == 0 && answersVersion(ran.value.out);
}

export async function install(inv: Invocation): Promise<int32> {
	if (inv.carried === null || inv.haroDir === null) {
		throw new Error("install invoked without carried and haroDir");
	}
	const here = cwd();
	const carried = resolve(inv.carried, here);
	const haroDir = resolve(inv.haroDir, here);
	const done = await installImage(carried, haroDir, answersItsVersion);
	say(done.ok ? done.value : `haro-server install: ${done.error}`);
	return done.ok ? 0 : 1;
}
