import { removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { connectLocal } from "../../client/connect";
import { Linked, ServerLink, attach } from "../../client/link";
import { vtBuild } from "../../vt/snapshot";
import { ATTACH_TIMEOUT_MS, HELLO_COLS, HELLO_ROWS } from "../launch/attach";
import { fail } from "../launch/report";

when (!windows) {
	import { env } from "std/process";

	@include("signal.h");

	extern function kill(pid: int32, signal: int32): int32;
	extern const SIGTERM: int32 from "SIGTERM";
}

export interface PrivateServer {
	dir: string;
	path: string;
	first: Linked;
	stop: () => void;
}

export async function privateServer(what: string): Promise<PrivateServer> {
	when (windows) {
		fail(`${what}: a Haro server does not run on Windows yet`);
	} else {
		const dir = join(tmpDir(), `haro-${what}-${Date.now()}`);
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
				if (kill(daemon, SIGTERM) != 0) {
					console.log(`${what}: the server ${daemon} was already gone`);
				}
				const _removed = removeAll(dir);
			},
		};
	}
}
