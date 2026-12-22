import { ensureDir, isDir, realpath } from "std/fs";
import { dirname } from "std/fs/path";
import { cwd, execPath } from "std/process";

export function resourceRootOf(executable: string, fallback: string): string {
	if (executable == "") { return fallback; }
	const beside = dirname(executable);
	if (isDir(`${beside}/assets`)) { return beside; }
	const bundled = `${dirname(beside)}/Resources`;
	const inBundle = beside.endsWith("/Contents/MacOS");
	return inBundle && isDir(`${bundled}/assets`) ? bundled : fallback;
}

export function resourceRoot(): string {
	return resourceRootOf(realpath(execPath), cwd());
}

test "the server finds its assets beside its binary or in the app bundle it lives in" {
	const root = `${cwd()}/out/resourceRoot`;
	const plain = `${root}/plain`;
	const app = `${root}/Haro Server.app/Contents`;
	assert ensureDir(`${plain}/assets`).ok &&
		ensureDir(`${app}/MacOS`).ok &&
		ensureDir(`${app}/Resources/assets`).ok;
	assert resourceRootOf(`${plain}/haro-server`, "elsewhere") == plain;
	assert resourceRootOf(`${app}/MacOS/haro-server`, "elsewhere") ==
		`${app}/Resources`;
	assert resourceRootOf(`${root}/bare/haro-server`, "elsewhere") == "elsewhere";
	assert resourceRootOf("", "elsewhere") == "elsewhere";
}
