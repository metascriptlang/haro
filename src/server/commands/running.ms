import { readFile } from "std/fs";
import { Invocation } from "../cli";
import { askRestart, askStatus, askStop, retireOlder } from "../control";
import { proxy } from "../proxy";
import { socketPath } from "../transport";
import { start } from "./start";
import { logIn, logged, say, stateDirOf } from "./stateLog";

export async function status(): Promise<int32> {
	const got = await askStatus(socketPath());
	if (!got.ok) {
		say(got.error);
		return 1;
	}
	const report = got.value;
	say(`pid ${report.pid}`);
	for (const l of report.listeners) { say(`listening ${l}`); }
	say(`attached clients ${report.clients.length}`);
	for (const c of report.clients) { say(`  ${c}`); }
	return 0;
}

// A planned restart: the running server hands its programs to its holders and
// exits, and this binary starts the next server, which takes them over.
export async function restart(inv: Invocation): Promise<int32> {
	const got = await askRestart(socketPath());
	if (!got.ok) {
		say(got.error);
		return 1;
	}
	say(`haro server ${got.value} handed its programs over`);
	return await start(inv, say);
}

export async function stop(): Promise<int32> {
	const got = await askStop(socketPath());
	if (!got.ok) {
		say(got.error);
		return 1;
	}
	say(`haro server ${got.value} stopped`);
	return 0;
}

export function logs(inv: Invocation): int32 {
	const log = logIn(stateDirOf(inv));
	const said = readFile(log);
	if (!said.ok) {
		say(
			`no log at ${log}: start writes it; a server under systemd ` +
				"or launchd logs where that manager logs",
		);
		return 1;
	}
	console.log(said.value.trimEnd());
	return 0;
}

export async function bridged(inv: Invocation): Promise<int32> {
	const retired = await retireOlder(socketPath());
	if (!retired.ok) {
		logged(`haro-server proxy: the older server stays: ${retired.error}`);
	}
	const done = await proxy(
		socketPath(),
		async (): Promise<boolean> => (await start(inv, logged)) == 0,
	);
	if (!done.ok) {
		logged(`haro-server proxy: ${done.error}`);
		return 1;
	}
	return 0;
}
