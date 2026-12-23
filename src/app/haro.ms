import { argv, exit } from "std/process";
import { destinationOf } from "../client/destination";
import { parseTool } from "../command/frontDoor";
import { shareHiddenConsole } from "../process/hiddenConsole";
import { readConfig } from "./configWatch";
import { flagValue, hasFlag } from "./launch/flags";
import { HaroApp, open } from "./launch/haroApp";
import { fail, failVisibly } from "./launch/report";
import { refuse, runTool } from "./launch/toolModes";
import {
	runClient,
	runRemote,
	runReplay,
	runShell,
} from "./launch/windowModes";
import {
	asksWindowSmoke,
	runAttachSmoke,
	runHostsSmoke,
	runWindowSmoke,
} from "./smoke/run";
import { mark } from "./stats";
import { writeViewFiles } from "./views/viewFiles";

async function runAttached(app: HaroApp): Promise<int32> {
	const shell = flagValue("--shell");
	if (shell !== null) {
		when (windows) {
			return await runShell(app, shell);
		} else {
			fail(
				"--shell picks the shell only on Windows; " +
					"elsewhere the server runs command from config.ms",
			);
		}
	}
	if (hasFlag("--smoke-attach")) {
		return await runAttachSmoke(app);
	}
	if (hasFlag("--smoke-hosts")) {
		return await runHostsSmoke(app);
	}
	if (asksWindowSmoke()) {
		return await runWindowSmoke(app);
	}
	const remote = flagValue("--connect");
	if (remote === null) {
		return await runClient(app);
	}
	const destination = destinationOf(remote);
	if (!destination.ok) {
		failVisibly(`--connect: ${destination.error}`);
	}
	return await runRemote(app, destination.value);
}

async function runWindow(): Promise<int32> {
	shareHiddenConsole();
	const app = HaroApp.open();
	app.stats.mark("main", Date.now());
	app.config.readConfig();
	app.stats.mark("config", Date.now());
	const recording = flagValue("--replay");
	if (recording !== null) {
		return await runReplay(app, recording);
	}
	return await runAttached(app);
}

async function main(): Promise<int32> {
	const viewRule = flagValue("--view-files");
	if (viewRule !== null) {
		const written = writeViewFiles(viewRule);
		if (!written.ok) {
			fail(`--view-files: ${written.error}`);
		}
		return 0;
	}
	const tool = parseTool(argv.slice(1));
	if (!tool.ok) {
		return refuse(tool.error);
	}
	if (tool.value !== null) {
		return await runTool(tool.value);
	}
	return await runWindow();
}

when (!testBuild) {
	exit(await main());
}
