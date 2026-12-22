import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { env } from "std/process";

when (!windows) {
	@include("unistd.h");

	extern function getuid(): uint32;
}

const SOCKET_NAME = "haro.sock";

export function socketPath(): string {
	const chosen = env.get("HARO_SOCKET");
	return chosen != "" ? chosen : defaultSocketPath();
}

export function defaultSocketPath(): string {
	const runtime = env.get("XDG_RUNTIME_DIR");
	if (runtime != "") { return join(join(runtime, "haro"), SOCKET_NAME); }
	when (windows) {
		return join(join(tmpDir(), "haro"), SOCKET_NAME);
	} else {
		return join(join(tmpDir(), `haro-${getuid()}`), SOCKET_NAME);
	}
}
