import { exists } from "std/fs";
import { Connection, connectToUnix } from "../server/transport";
import { answeringBuild, askStop } from "../server/control";
import { HARO_BUILD } from "../server/buildVersion";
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

// A server of another build than this window is replaced by the one this window installed: it stops,
// keeping its workspace, and the new server reopens every pane and resumes its agents. `replace` is only
// for a window that carries its server, so a development run never stops the person's server.
async function replaced(path: string, first: Connection): Promise<boolean> {
	const running = await answeringBuild(path);
	if (running === null || running == HARO_BUILD) { return false; }
	first.close();
	const stopped = await askStop(path);
	if (!stopped.ok) {
		console.error(`Haro could not replace the server of build ${running == "" ? "before protocol 11" : running}: ${stopped.error}`);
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
