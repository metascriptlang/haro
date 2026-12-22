import { dirname } from "std/fs/path";
import { homeDir } from "std/os";
import { env } from "std/process";
import { defaultSocketPath } from "./transport";

export function stateDir(): string {
	const xdg = env.get("XDG_STATE_HOME");
	if (xdg != "") { return `${xdg}/haro`; }
	when (macos) {
		return `${homeDir()}/Library/Logs/haro`;
	} else {
		return `${homeDir()}/.local/state/haro`;
	}
}

// What a server keeps in the state directory is named after its socket; a socket
// outside the default directory adds a hash of its directory, so a server on
// another HARO_SOCKET never reads, overwrites or locks the person's own.
export function instanceName(socket: string, defaultSocket: string): string {
	const name = (socket.split("/").pop() ?? "").replaceAll(".", "-");
	const dir = dirname(socket);
	if (dir == dirname(defaultSocket)) { return name; }
	let hash: uint32 = 2166136261;
	for (const b of dir.asBytes()) {
		hash = ((hash ^ (b as uint32)) * 16777619) as uint32;
	}
	return `${name}-${hash.toString(16).padStart(8, "0")}`;
}

export function keptWorkspacePath(
	socket: string,
	defaultSocket: string = defaultSocketPath(),
): string {
	return `${stateDir()}/workspace-${instanceName(socket, defaultSocket)}.bin`;
}

export function coreLockPath(
	socket: string,
	defaultSocket: string = defaultSocketPath(),
): string {
	return `${stateDir()}/core-${instanceName(socket, defaultSocket)}.lock`;
}

test "a server on the default socket keeps its workspace where it always did, and one on another socket keeps its own" {
	const home = "/tmp/haro-501/haro.sock";
	assert keptWorkspacePath(home, home).endsWith("/workspace-haro-sock.bin");
	const other = keptWorkspacePath("/tmp/check-1/run/haro.sock", home);
	assert other != keptWorkspacePath(home, home) &&
		other.includes("/workspace-haro-sock-");
	assert other != keptWorkspacePath("/tmp/check-2/run/haro.sock", home);
	assert coreLockPath(home, home) !=
		coreLockPath("/tmp/check-1/run/haro.sock", home);
}
