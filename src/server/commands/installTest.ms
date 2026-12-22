when (!macos && !windows) {
	import {
		chmod,
		ensureDir,
		exists,
		realpath,
		removeAll,
		writeFile,
	} from "std/fs";
	import { dirname, join } from "std/fs/path";
	import { tmpDir } from "std/os";
	import { versionLine } from "../../client/serverVersion";
	import { parseArgs } from "../cli";
	import { install } from "./install";

	function makeFakeServer(dir: string): void {
		const exe = join(dir, "haro-server");
		const versionOut = versionLine("0");
		const script = `#!/bin/sh\n[ "$1" = "version" ] && printf '${versionOut}\\n' && exit 0; exit 0\n`;
		if (!writeFile(exe, script).ok) {
			throw new Error(`cannot write fake server at ${exe}`);
		}
		if (!chmod(exe, 0o755).ok) {
			throw new Error(`cannot chmod fake server at ${exe}`);
		}
	}

	test "install handler stages resources beside the executable and returns 0" {
		const root = join(tmpDir(), `haro-install-cli-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		if (!ensureDir(carried).ok) { throw new Error("cannot create carried"); }
		makeFakeServer(carried);
		const resourceFiles = [
			"assets/shell/marker",
			"assets/haro/marker",
			"metascript/std/marker",
		];
		for (const f of resourceFiles) {
			const p = join(carried, f);
			if (!ensureDir(dirname(p)).ok || !writeFile(p, "resource").ok) {
				throw new Error(`cannot write resource ${f}`);
			}
		}
		const parsed = parseArgs(["install", carried, haroDir]);
		assert parsed.ok, parsed.ok ? "" : parsed.error;
		const code = await install(parsed.value);
		assert code == 0, `install returned ${code}`;
		const binPath = join(haroDir, "bin/haro-server");
		assert exists(binPath), `bin entry missing at ${binPath}`;
		const slot = dirname(realpath(binPath));
		for (const f of resourceFiles) {
			assert exists(join(slot, f)), `missing resource ${f} in slot ${slot}`;
		}
		const _gone = removeAll(root);
	}

	test "install handler rejects an invalid candidate and leaves the prior image active" {
		const root = join(tmpDir(), `haro-install-cli-inv-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		if (!ensureDir(carried).ok) { throw new Error("cannot create carried"); }
		makeFakeServer(carried);
		const r1 = parseArgs(["install", carried, haroDir]);
		assert r1.ok;
		assert (await install(r1.value)) == 0;
		const firstSlot = realpath(join(haroDir, "bin/haro-server"));
		if (
			!writeFile(
				join(carried, "haro-server"),
				"#!/bin/sh\necho wrong version\n",
			).ok
		) {
			throw new Error("cannot write bad server");
		}
		const r2 = parseArgs(["install", carried, haroDir]);
		assert r2.ok;
		assert (await install(r2.value)) ==
			1, "expected exit 1 for invalid candidate";
		assert realpath(join(haroDir, "bin/haro-server")) ==
			firstSlot, "prior image must remain active";
		const _gone = removeAll(root);
	}
}
