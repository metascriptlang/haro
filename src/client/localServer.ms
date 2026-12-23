import { exists } from "std/fs";
import { dirname, join } from "std/fs/path";
import { homeDir } from "std/os";
import { env, execPath } from "std/process";
import { HARO_RELEASE } from "../server/buildVersion";
import { BIN_ENTRY, BUNDLED_SERVER, localServerPath } from "../server/paths";
import { run } from "./serverProcess";
import { answersVersion, keepsInstalled, versionOf } from "./serverVersion";

when (macos) {
	import { installMacosBundle } from "./serverInstall";
} else when (windows) {
	import { installWindowsServer } from "./serverInstall";
} else {
	import { installPlainServer } from "./serverInstall";
}

when (windows) {
	const BUNDLED_SERVERS = "resources/servers";
} else {
	const BUNDLED_SERVERS = "../Resources/servers";
}

export function serversDir(): string {
	const chosen = env.get("HARO_SERVERS");
	if (chosen != "") { return chosen; }
	const beside = join(dirname(execPath), "servers");
	const bundled = join(dirname(execPath), BUNDLED_SERVERS);
	return exists(beside) || !exists(bundled) ? beside : bundled;
}

export function serverIn(dir: string): string {
	const bundled = join(dir, BUNDLED_SERVER);
	return exists(bundled) ? bundled : join(dir, BIN_ENTRY);
}

export function platformOf(uname: string): string | null {
	return match (uname.trim()) {
		"Linux x86_64" => "linux-x64",
		"Linux aarch64" | "Linux arm64" => "linux-arm64",
		"Darwin arm64" => "macos-arm64",
		"Darwin x86_64" => "macos-x64",
		_ => null,
	};
}

export async function localServer(
	keepNotOlder: boolean = false,
): Promise<Result<string, string>> {
	const validate = async (exe: string): Promise<boolean> => {
		const v = await run([exe, "version"]);
		return v.ok && v.value.code == 0 && answersVersion(v.value.out);
	};
	const canonical = localServerPath();
	if (keepNotOlder && env.get("HARO_SERVERS") == "" && exists(canonical)) {
		const v = await run([canonical, "version"]);
		if (
			keepsInstalled(
				v.ok && v.value.code == 0 ? versionOf(v.value.out) : null,
				HARO_RELEASE,
			)
		) {
			return Result.ok(canonical);
		}
	}
	const haroDir = join(homeDir(), ".haro");
	when (windows) {
		const carried = join(serversDir(), "windows-x64");
		return await installWindowsServer(carried, haroDir, validate);
	} else {
		const uname = try await run(["uname", "-sm"]);
		const platform = uname.code == 0 ? platformOf(uname.out) : null;
		if (platform === null) {
			return Result.err(`no Haro server is built for ${uname.out.trim()}`);
		}
		const carried = join(serversDir(), platform);
		when (macos) {
			return await installMacosBundle(carried, haroDir, validate);
		} else {
			return await installPlainServer(carried, haroDir, validate);
		}
	}
}

test "uname names the server binary built for the host's system" {
	assert platformOf("Linux x86_64\n") == "linux-x64";
	assert platformOf("Linux aarch64") == "linux-arm64";
	assert platformOf("Darwin arm64") == "macos-arm64";
	assert platformOf("Darwin x86_64") == "macos-x64";
	assert platformOf("FreeBSD amd64") === null;
}
