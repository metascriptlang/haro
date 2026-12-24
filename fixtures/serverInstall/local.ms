import { dirname, join } from "std/fs/path";
import { argv, env } from "std/process";
import { homeDir } from "std/os";
import { connectLocal } from "../../src/client/connect";
import { localServer } from "../../src/client/localServer";
import { sshDial } from "../../src/client/ssh";
import { localServerPath } from "../../src/server/paths";

when (!testBuild) {
	const expected = argv.length > 1 ? argv[1] : "";
	if (!expected.endsWith("/isolated-home") || homeDir() != expected) {
		throw new Error("local install fixture requires its isolated HOME");
	}
	const mode = argv.length > 2 ? argv[2] : "";
	if (mode != "connect" && env.get("HARO_SERVERS") == "") {
		throw new Error("local install fixture requires its carrier override");
	}
	if (mode == "ssh") {
		const root = dirname(expected);
		if (env.get("HARO_INSTALL_REMOTE_HOME") != join(root, "đường dẫn/remote") ||
			!env.get("PATH").startsWith(`${join(root, "bin")}:`)) {
			throw new Error("SSH fixture requires its isolated remote and transport");
		}
		const result = await sshDial("fixture")((): void => {});
		if (!result.ok) { throw new Error(result.error.why); }
		result.value.close();
	} else if (mode == "connect") {
		const socket = join(dirname(expected), "probe.sock");
		if (env.get("HARO_SOCKET") != socket || env.get("HARO_SERVERS") != "") {
			throw new Error("connect fixture requires its private socket and bundled carrier");
		}
		const connected = await connectLocal(socket);
		if (!connected.ok) { throw new Error(connected.error); }
		connected.value.close();
		console.log(localServerPath());
	} else {
		const installed = await localServer();
		if (!installed.ok) { throw new Error(installed.error); }
		console.log(installed.value);
	}
}
