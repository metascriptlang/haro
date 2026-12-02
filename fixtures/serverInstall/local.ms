import { dirname, join } from "std/fs/path";
import { argv, env } from "std/process";
import { homeDir } from "std/os";
import { localServer, sshDial } from "../../src/client/ssh";

when (!testBuild) {
	const expected = argv.length > 1 ? argv[1] : "";
	if (!expected.endsWith("/isolated-home") || homeDir() != expected ||
		env.get("HARO_SERVERS") == "") {
		throw new Error("local install fixture requires its isolated HOME and carrier override");
	}
	if (argv.length > 2 && argv[2] == "ssh") {
		const root = dirname(expected);
		if (env.get("HARO_INSTALL_REMOTE_HOME") != join(root, "đường dẫn/remote") ||
			!env.get("PATH").startsWith(`${join(root, "bin")}:`)) {
			throw new Error("SSH fixture requires its isolated remote and transport");
		}
		const result = await sshDial("fixture")((): void => {});
		if (!result.ok) { throw new Error(result.error.why); }
		result.value.close();
	} else {
		const installed = await localServer();
		if (!installed.ok) { throw new Error(installed.error); }
		console.log(installed.value);
	}
}
