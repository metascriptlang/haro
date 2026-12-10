import { exists } from "std/fs";
import { Connection, connectToUnix } from "../server/transport";
import { ServerBuild, answeringBuild, askRestart, askStop } from "../server/control";
import { handsOver } from "../server/protocol";
import { HARO_BUILD, HARO_BUILT_AT } from "../server/buildVersion";
import { Dial, DialError, offline } from "./link";
import { localServer, run } from "./ssh";

const CONNECT_TIMEOUT_MS: int32 = 2000;

async function startServer(server: string): Promise<Result<void, string>> {
	if (!exists(server)) {
		return Result.err(
			`no Haro server at ${server}: build one with 'msc build serverInstall' and name out/haro-server with HARO_SERVERS`,
		);
	}
	const started = try await run([server, "start"]);
	if (started.code != 0) { return Result.err(`${server} start: ${started.out.trim()}`); }
	return Result.ok(null);
}

// Only a server built before this window is replaced, so two windows of different builds never take
// turns replacing it: the older window attaches to the newer server.
export function replaces(running: ServerBuild, build: string, builtAt: int64): boolean {
	return running.build != build && running.builtAt < builtAt;
}

// A replaced server stops, keeping its workspace, and the one this window installed reopens every pane
// and resumes its agents. `replace` is only for a window that carries its server, so a development run
// never stops the person's server.
async function replaced(path: string, first: Connection): Promise<boolean> {
	const running = await answeringBuild(path);
	if (running === null || !replaces(running, HARO_BUILD, HARO_BUILT_AT)) {
		if (running !== null && running.build != HARO_BUILD) {
			console.error(`Haro attaches to the server of build ${running.build}, which is not older than its own ${HARO_BUILD}`);
		}
		return false;
	}
	first.close();
	const stopped = handsOver(running.version) ? await askRestart(path) : await askStop(path);
	if (!stopped.ok) {
		console.error(`Haro could not replace the server of build ${running.build == "" ? "before protocol 11" : running.build}: ${stopped.error}`);
	}
	return true;
}

test "a window replaces only a server built before it" {
	assert replaces({ build: "", builtAt: 0, version: 10 }, "b2", 200), "a server before protocol 11 is older";
	assert replaces({ build: "b1", builtAt: 0, version: 11 }, "b2", 200), "a server before protocol 12 is older";
	assert replaces({ build: "b1", builtAt: 100, version: 12 }, "b2", 200);
	assert !replaces({ build: "b3", builtAt: 300, version: 13 }, "b2", 200), "a newer server stays";
	assert !replaces({ build: "b2", builtAt: 200, version: 13 }, "b2", 200), "the same build stays";
	assert !replaces({ build: "b1", builtAt: 100, version: 13 }, "b2", 0), "a window without a build time replaces nothing";
}

export async function connectLocal(path: string, replace: boolean = false): Promise<Result<Connection, string>> {
	const first = await connectToUnix(path, CONNECT_TIMEOUT_MS);
	const installed = await localServer(true);
	if (first.ok) {
		if (!installed.ok) { console.error(`Haro could not install its server: ${installed.error}`); }
		if (!installed.ok || !replace || HARO_BUILD == "dev" || !(await replaced(path, first.value))) {
			return Result.ok(first.value);
		}
	}
	const started: Result<void, string> = installed.ok ? await startServer(installed.value) :
		Result.err(installed.error);
	const again = await connectToUnix(path, CONNECT_TIMEOUT_MS);
	if (again.ok) { return Result.ok(again.value); }
	return Result.err(started.ok ? `the Haro server started but never answered at ${path}` : started.error);
}

export function dialLocal(path: string, replace: boolean = false): Dial {
	return async (uploading: () => void): Promise<Result<Connection, DialError>> => {
		const c = await connectLocal(path, replace);
		return c.ok ? Result.ok(c.value) : Result.err(offline(c.error));
	};
}

export function dialUnix(path: string): Dial {
	return async (uploading: () => void): Promise<Result<Connection, DialError>> => {
		const c = await connectToUnix(path, CONNECT_TIMEOUT_MS);
		return c.ok ? Result.ok(c.value) : Result.err(offline(`no server at ${path}: ${c.error.toString()}`));
	};
}
