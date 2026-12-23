import { removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { env } from "std/process";
import { connectLocal } from "../../client/connect";
import { Linked, ServerLink, attach } from "../../client/link";
import { vtBuild } from "../../vt/snapshot";
import { ATTACH_TIMEOUT_MS, HELLO_COLS, HELLO_ROWS } from "../launch/attach";
import { fail } from "../launch/report";

when (windows) {
	import { spawn } from "std/process";
	import { localServerPath } from "../../server/paths";

	const STOP_MS: int32 = 10000;

	function ended(daemon: int32): boolean {
		const stopping = spawn(localServerPath(), ["stop"]);
		return stopping.ok && stopping.value.wait(STOP_MS).ok;
	}
} else {
	@include("signal.h");

	extern function kill(pid: int32, signal: int32): int32;
	extern const SIGTERM: int32 from "SIGTERM";

	function ended(daemon: int32): boolean {
		return kill(daemon, SIGTERM) == 0;
	}
}

export interface PrivateServer {
	dir: string;
	path: string;
	first: Linked;
	stop: () => void;
}

export async function privateServer(what: string): Promise<PrivateServer> {
	const dir = join(tmpDir(), `${what}-${Date.now()}`);
	const path = join(dir, "haro.sock");
	const _chosen = env.set("HARO_SOCKET", path);
	const started = await connectLocal(path);
	if (!started.ok) { fail(`${what}: ${started.error}`); }
	const link = new ServerLink(started.value);
	link.begin();
	const attached = await attach(
		link, vtBuild(), HELLO_COLS, HELLO_ROWS, ATTACH_TIMEOUT_MS,
	);
	if (!attached.ok) { fail(`${what}: ${attached.error.why}`); }
	const daemon = attached.value.serverPid;
	return {
		dir,
		path,
		first: { link, attached: attached.value },
		stop: (): void => {
			if (!ended(daemon)) {
				console.log(`${what}: the server ${daemon} was already gone`);
			}
			const _removed = removeAll(dir);
		},
	};
}
