import { argv, exit } from "std/process";
import { versionLine } from "../client/serverVersion";
import { vtBuild } from "../vt/vt";
import { Invocation, USAGE, Verb, parseArgs } from "./cli";
import { hold } from "./commands/hold";
import { install } from "./commands/install";
import { agent, focus, resume } from "./commands/pane";
import { run } from "./commands/run";
import { bridged, logs, restart, status, stop } from "./commands/running";
import { start } from "./commands/start";
import { logged, say } from "./commands/stateLog";

when (macos) {
	import { env } from "std/process";
	import { DETACH_ENV, SENTINEL } from "./launchd/job";
	import { detachFromJob, receiveFromLauncher } from "./launchd/launch";

	// What a launchd job does before it is a server: detach another process, or
	// take over the command line the launcher sends. The error is the code this
	// process exits with.
	async function fromLauncher(
		args: string[],
	): Promise<Result<string[], int32>> {
		const socket = env.get(DETACH_ENV);
		if (socket != "") {
			logged(`haro server: ${detachFromJob(socket)}`);
			return Result.err(1);
		}
		if (args.length != 2) {
			logged(`haro server: ${SENTINEL} needs the launcher's socket`);
			return Result.err(2);
		}
		const received = await receiveFromLauncher(args[1]);
		if (!received.ok) {
			logged(`haro server: launchd detach failed: ${received.error}`);
			return Result.err(1);
		}
		return Result.ok(received.value);
	}
}

function told(text: string): int32 {
	say(text);
	return 0;
}

async function perform(inv: Invocation, fromLaunchd: boolean): Promise<int32> {
	return match (inv.verb) {
		Verb.Run => await run(inv, fromLaunchd),
		Verb.Start => await start(inv, say),
		Verb.Proxy => await bridged(inv),
		Verb.Focus => await focus(inv),
		Verb.Resume => await resume(inv),
		Verb.Agent => await agent(inv),
		Verb.Version => told(versionLine(vtBuild())),
		Verb.Status => await status(),
		Verb.Stop => await stop(),
		Verb.Restart => await restart(inv),
		Verb.Logs => logs(inv),
		Verb.Install => await install(inv),
		Verb.Hold => await hold(inv),
		Verb.Help => told(USAGE),
	};
}

async function main(args: string[]): Promise<int32> {
	when (windows) {
		say("haro-server does not run on Windows yet");
		return 1;
	}
	let given = args;
	let fromLaunchd = false;
	when (macos) {
		if (args.length > 0 && args[0] == SENTINEL) {
			const received = await fromLauncher(args);
			if (!received.ok) { return received.error; }
			given = received.value;
			fromLaunchd = true;
		}
	}
	const parsed = parseArgs(given);
	if (!parsed.ok) {
		console.error(`haro-server: ${parsed.error}\n\n${USAGE}`);
		return 2;
	}
	return await perform(parsed.value, fromLaunchd);
}

when (!testBuild) {
	exit(await main(argv.slice(1)));
}
