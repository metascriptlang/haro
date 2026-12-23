import { exists } from "std/fs";
import { Connection, connectToUnix } from "../server/transport";
import {
	SERVER_START_MS,
	answeringBuild,
	askRestart,
	askStop,
	replaces,
	ServerBuild,
} from "../server/control";
import { anotherLogin, graphicLogin, loginLives } from "../server/loginSession";
import { handsOver } from "../server/protocol";
import { HARO_BUILD, HARO_RELEASE } from "../server/buildVersion";
import { Dial, DialError, offline } from "./link";
import { localServer } from "./localServer";

when (windows) {
	import { Ran, run } from "./serverProcess";

	const START_COMMAND_MS: int32 = 2 * SERVER_START_MS + 10000;

	function startCommand(server: string): Promise<Result<Ran, string>> {
		return run([server, "start"], START_COMMAND_MS);
	}
} else {
	import { run } from "./socketChild";
	import { Ran } from "./serverProcess";

	function startCommand(server: string): Promise<Result<Ran, string>> {
		return run([server, "start"]);
	}
}

const CONNECT_TIMEOUT_MS: int32 = 2000;

async function startServer(server: string): Promise<Result<void, string>> {
	if (!exists(server)) {
		return Result.err(
			`no Haro server at ${server}: build one with 'msc build serverInstall' and name out/haro-server with HARO_SERVERS`,
		);
	}
	const started = try await startCommand(server);
	if (started.code != 0) { return Result.err(`${server} start: ${started.out.trim()}`); }
	return Result.ok(null);
}

let refreshed = false;

// Once per window: a login the next server does not take on either must not restart it at every dial.
async function startedBeforeLogin(running: ServerBuild): Promise<boolean> {
	const login = graphicLogin();
	if (refreshed || !handsOver(running.version) || !anotherLogin(login, running.login)) { return false; }
	refreshed = await loginLives(login);
	return refreshed;
}

// A replaced server stops, keeping its workspace, and the one this window installed reopens every pane
// and resumes its agents. `replace` is only for a window that carries its server, so a development run
// never stops the person's server.
async function replaced(path: string, first: Connection): Promise<boolean> {
	const running = await answeringBuild(path);
	const relogin = running !== null && await startedBeforeLogin(running);
	if (running === null || (!relogin && !replaces(running, HARO_BUILD, HARO_RELEASE))) {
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
