import { dirname, join } from "std/fs/path";
import { homeDir } from "std/os";
import { BUNDLED_SERVER, serverPath } from "../server/paths";

const SSH = "ssh";

function quoted(arg: string): string {
	return `'${arg.replaceAll("'", "'\\''")}'`;
}

function serverCommand(): string {
	return `~/${quoted(serverPath())}`;
}

export function versionCommand(): string {
	return `${serverCommand()} version`;
}

export function proxyCommand(socket: string | null): string {
	if (socket === null) { return `${serverCommand()} proxy`; }
	const place = `HARO_SOCKET=${quoted(socket)}`;
	const state = quoted(dirname(socket));
	return (
		`env ${place} ${serverCommand()} proxy --state-dir ${state}`
	);
}

function unpackScript(): string {
	return (
		`set -e; d="$HOME/.haro"; mkdir -p "$d"; ` +
		`t=$(mktemp -d "$d/.upload-XXXXXX"); trap 'rm -rf "$t"' EXIT; ` +
		`tar -xzf - -C "$t"; p="$t/haro-server"; ` +
		`if [ -d "$t/Haro Server.app" ]; then p="$t/${BUNDLED_SERVER}"; fi; ` +
		`"$p" install "$t" "$d"`
	);
}

export function uploadCommand(destination: string, bundle: string): string[] {
	const streamed = 'COPYFILE_DISABLE=1 tar -czf - -C "$0" . | "$@"';
	const unpack = `sh -c ${quoted(unpackScript())}`;
	return ["/bin/sh", "-c", streamed, bundle, ...sshArgs(destination, unpack)];
}

export function controlDir(): string {
	return join(join(homeDir(), ".haro"), "ssh");
}

function sshOptions(): string[] {
	return [
		"-o",
		"BatchMode=yes",
		"-o",
		"ConnectTimeout=10",
		"-o",
		"ControlMaster=auto",
		"-o",
		`ControlPath=${join(controlDir(), "%C")}`,
		"-o",
		"ControlPersist=300",
		"-o",
		"ServerAliveInterval=15",
		"-o",
		"ServerAliveCountMax=3",
	];
}

export function sshArgs(destination: string, command: string): string[] {
	return [SSH, ...sshOptions(), "--", destination, command];
}

export function paneCommand(destination: string): string {
	const args = [SSH, "-t", ...sshOptions(), "--", destination];
	return args.map(quoted).join(" ");
}

test "the fallback pane runs ssh with every argument quoted for the shell" {
	const command = paneCommand("me@box");
	assert command.startsWith("'ssh' '-t' '-o' 'BatchMode=yes'");
	assert command.endsWith("'--' 'me@box'");
	assert quoted("it's") == "'it'\\''s'";
}

test "the remote install and the proxy run exactly these commands" {
	assert unpackScript() ==
		`set -e; d="$HOME/.haro"; mkdir -p "$d"; ` +
			`t=$(mktemp -d "$d/.upload-XXXXXX"); trap 'rm -rf "$t"' EXIT; ` +
			`tar -xzf - -C "$t"; p="$t/haro-server"; ` +
			`if [ -d "$t/Haro Server.app" ]; then ` +
			`p="$t/Haro Server.app/Contents/MacOS/haro-server"; fi; ` +
			`"$p" install "$t" "$d"`;
	assert proxyCommand(null) == "~/'.haro/bin/haro-server' proxy";
	assert proxyCommand("/run/h/s.sock") ==
		"env HARO_SOCKET='/run/h/s.sock' ~/'.haro/bin/haro-server' proxy " +
			"--state-dir '/run/h'";
	const args = sshArgs("me@box", "uname -sm");
	assert args[0] == "ssh" && args.slice(-3).join(" ") == "-- me@box uname -sm";
	const options = args
		.slice(1, -3)
		.filter((a: string): boolean => !a.startsWith("ControlPath="));
	assert options.join(" ") ==
		"-o BatchMode=yes -o ConnectTimeout=10 " +
			"-o ControlMaster=auto -o -o ControlPersist=300 " +
			"-o ServerAliveInterval=15 -o ServerAliveCountMax=3";
	assert args.some(
		(a: string): boolean =>
			a.startsWith("ControlPath=") && a.endsWith("/.haro/ssh/%C"),
	);
}
