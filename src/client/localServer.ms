import { exists } from "std/fs";
import { dirname, join } from "std/fs/path";
import { homeDir } from "std/os";
import { env, execPath } from "std/process";
import { HARO_RELEASE } from "../server/buildVersion";
import { BIN_ENTRY, BUNDLED_SERVER, localServerPath } from "../server/paths";
import { installMacosBundle, installPlainServer } from "./serverInstall";
import { run } from "./serverProcess";
import { answersVersion, keepsInstalled, versionOf } from "./serverVersion";

export function serversDir(): string {
	const chosen = env.get("HARO_SERVERS");
	if (chosen != "") { return chosen; }
	const beside = join(dirname(execPath), "servers");
	const bundled = join(
		join(join(dirname(execPath), ".."), "Resources"),
		"servers",
	);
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
	const uname = try await run(["uname", "-sm"]);
	const platform = uname.code == 0 ? platformOf(uname.out) : null;
	if (platform === null) {
		return Result.err(`no Haro server is built for ${uname.out.trim()}`);
	}
	const carried = join(serversDir(), platform);
	const haroDir = join(homeDir(), ".haro");
	when (macos) {
		return await installMacosBundle(carried, haroDir, validate);
	} else when (!windows) {
		return await installPlainServer(carried, haroDir, validate);
	} else {
		return Result.err("local server is not available on Windows");
	}
}

test "uname names the server binary built for the host's system" {
	assert platformOf("Linux x86_64\n") == "linux-x64";
	assert platformOf("Linux aarch64") == "linux-arm64";
	assert platformOf("Darwin arm64") == "macos-arm64";
	assert platformOf("Darwin x86_64") == "macos-x64";
	assert platformOf("FreeBSD amd64") === null;
}
