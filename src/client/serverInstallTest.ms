import { chmod, ensureDir, exists, readDir, readFile, realpath, removeAll, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { run } from "./serverProcess";
import {
	ACTIVE_SUBDIR, BIN_ENTRY, BIN_SUBDIR, BUNDLE_EXECUTABLE, BUNDLE_SUBPATH, VERSIONS_SUBDIR,
	installMacosBundle, installPlainServer,
} from "./serverInstall";

when (macos) {
	async function writeFakeBundleWithId(bundleDir: string, version: string, bundleId: string): Promise<void> {
		const exe = join(bundleDir, BUNDLE_EXECUTABLE);
		const contents = join(bundleDir, "Contents");
		const resources = join(contents, "Resources");
		const infoPlist = join(contents, "Info.plist");
		const plist = `<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>haro-server</string><key>CFBundleIdentifier</key><string>${bundleId}</string></dict></plist>`;
		if (!ensureDir(dirname(exe)).ok) { throw new Error(`1-ensureDir at ${bundleDir}`); }
		if (!ensureDir(resources).ok) { throw new Error(`2-ensureDir at ${bundleDir}`); }
		if (!writeFile(infoPlist, plist).ok) { throw new Error(`3-writeFile at ${bundleDir}`); }
		if (!writeFile(join(resources, "version.txt"), version).ok) { throw new Error(`4-writeFile at ${bundleDir}`); }
		const copied = await run(["/bin/cp", "-f", "/usr/bin/true", exe]);
		if (!copied.ok || copied.value.code != 0) { throw new Error(`5-cp at ${exe}: ${copied.ok ? copied.value.err : copied.error}`); }
		const signed = await run(["/usr/bin/codesign", "--sign", "-", "--force", bundleDir]);
		if (!signed.ok || signed.value.code != 0) { throw new Error(`6-codesign at ${bundleDir}: ${signed.ok ? signed.value.err : signed.error}`); }
	}

	async function writeFakeBundle(bundleDir: string, version: string): Promise<void> {
		await writeFakeBundleWithId(bundleDir, version, "dev.haro.server");
	}

	async function validates(stagedExe: string): Promise<boolean> {
		const ran = await run([stagedExe]);
		return ran.ok && ran.value.code == 0;
	}

	function versionIn(haroDir: string): string {
		const r = readFile(join(join(join(join(haroDir, ACTIVE_SUBDIR), BUNDLE_SUBPATH), "Contents/Resources"), "version.txt"));
		return r.ok ? r.value.trim() : "";
	}

	async function inodeOf(path: string): Promise<string> {
		const ran = await run(["/usr/bin/stat", "-f", "%i", path]);
		return ran.ok && ran.value.code == 0 ? ran.value.out.trim() : "";
	}

	function retainedCount(versionsDir: string): int32 {
		const slots = readDir(versionsDir);
		let count: int32 = 0;
		for (const slot of slots) {
			const name = slot.length > 0 && slot[slot.length - 1] == "/" ? slot.slice(0, slot.length - 1) : slot;
			if (exists(join(join(join(versionsDir, name), BUNDLE_SUBPATH), BUNDLE_EXECUTABLE))) {
				count += 1;
			}
		}
		return count;
	}

	test "first install creates the fixed active bundle and bin entry" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "version-one");
		const r = await installMacosBundle(carried, haroDir, validates);
		assert r.ok, r.ok ? "" : r.error;
		const binPath = join(join(haroDir, BIN_SUBDIR), BIN_ENTRY);
		assert r.value == binPath;
		assert exists(join(join(join(haroDir, ACTIVE_SUBDIR), BUNDLE_SUBPATH), BUNDLE_EXECUTABLE));
		assert versionIn(haroDir) == "version-one", versionIn(haroDir);
		const _gone = removeAll(root);
	}

	test "update swaps the active bundle at the fixed physical path; prior image is retained in versions" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		const activeExe = join(join(join(haroDir, ACTIVE_SUBDIR), BUNDLE_SUBPATH), BUNDLE_EXECUTABLE);
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "version-one");
		const first = await installMacosBundle(carried, haroDir, validates);
		assert first.ok, first.ok ? "" : first.error;
		const inode1 = await inodeOf(activeExe);
		assert inode1 != "";
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "version-two");
		const second = await installMacosBundle(carried, haroDir, validates);
		assert second.ok, second.ok ? "" : second.error;
		assert second.value == first.value, `bin path must be stable: ${first.value} vs ${second.value}`;
		const inode2 = await inodeOf(activeExe);
		assert inode2 != inode1, `RENAME_SWAP must change inode at fixed active path: before=${inode1} after=${inode2}`;
		assert versionIn(haroDir) == "version-two", versionIn(haroDir);
		assert retainedCount(join(haroDir, VERSIONS_SUBDIR)) == 1, `expected 1 retained image`;
		const _gone = removeAll(root);
	}

	test "repeated updates retain all prior images; newest content is at the fixed active path" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		for (const v of ["one", "two", "three"]) {
			await writeFakeBundle(join(carried, BUNDLE_SUBPATH), v);
			const r = await installMacosBundle(carried, haroDir, validates);
			assert r.ok, r.ok ? "" : r.error;
		}
		assert versionIn(haroDir) == "three", versionIn(haroDir);
		assert retainedCount(join(haroDir, VERSIONS_SUBDIR)) == 2, `expected 2 retained images`;
		const _gone = removeAll(root);
	}

	test "a failed executable validation leaves the active bundle and bin entry unchanged" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "version-one");
		const first = await installMacosBundle(carried, haroDir, validates);
		assert first.ok, first.ok ? "" : first.error;
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "version-bad");
		const alwaysFail = async (_exe: string): Promise<boolean> => false;
		const bad = await installMacosBundle(carried, haroDir, alwaysFail);
		assert !bad.ok;
		assert versionIn(haroDir) == "version-one", `active must be unchanged: ${versionIn(haroDir)}`;
		assert retainedCount(join(haroDir, VERSIONS_SUBDIR)) == 0, `no retained images after failed install`;
		const _gone = removeAll(root);
	}

	test "installing from a source with no Haro Server.app returns an error without creating active" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const haroDir = join(root, "haro");
		const r = await installMacosBundle(join(root, "empty"), haroDir, validates);
		assert !r.ok;
		assert !exists(join(join(haroDir, ACTIVE_SUBDIR), BUNDLE_SUBPATH));
		const _gone = removeAll(root);
	}

	test "concurrent installs to the same haroDir serialize; both complete" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v1");
		let concurrent: int32 = 0;
		let peaked: int32 = 0;
		const tracking = async (_exe: string): Promise<boolean> => {
			concurrent += 1;
			if (concurrent > peaked) { peaked = concurrent; }
			await sleepAsync(50);
			concurrent -= 1;
			return true;
		};
		const a = installMacosBundle(carried, haroDir, tracking);
		const b = installMacosBundle(carried, haroDir, tracking);
		const results = await Promise.all([a, b]);
		assert results[0].ok, results[0].ok ? "" : results[0].error;
		assert results[1].ok, results[1].ok ? "" : results[1].error;
		assert peaked == 1, `concurrent peak was ${peaked}, expected 1 (serialized)`;
		const _gone = removeAll(root);
	}

	test "a throwing validator releases the install lock so a subsequent install can proceed" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v1");
		let threw = false;
		try {
			await installMacosBundle(carried, haroDir, async (_exe: string): Promise<boolean> => {
				throw new Error("validator threw intentionally");
			});
		} catch (_) {
			threw = true;
		}
		assert threw;
		const r = await installMacosBundle(carried, haroDir, validates);
		assert r.ok, r.ok ? "" : r.error;
		assert versionIn(haroDir) == "v1";
		const _gone = removeAll(root);
	}

	test "a bundle with the wrong signing identifier fails the signature check; active is unchanged" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v1");
		const first = await installMacosBundle(carried, haroDir, validates);
		assert first.ok, first.ok ? "" : first.error;
		const wrongCarried = join(root, "wrong");
		await writeFakeBundleWithId(join(wrongCarried, BUNDLE_SUBPATH), "v2", "dev.wrong.identifier");
		const bad = await installMacosBundle(wrongCarried, haroDir, validates);
		assert !bad.ok;
		assert bad.error.includes("signature check"), `expected signature error: ${bad.error}`;
		assert versionIn(haroDir) == "v1", `active must be unchanged: ${versionIn(haroDir)}`;
		const _gone = removeAll(root);
	}

	test "a tampered bundle fails the signature check; active is unchanged" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v1");
		const first = await installMacosBundle(carried, haroDir, validates);
		assert first.ok, first.ok ? "" : first.error;
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v2");
		if (!writeFile(join(join(join(carried, BUNDLE_SUBPATH), "Contents"), "Info.plist"), "<plist></plist>").ok) {
			throw new Error("cannot write tamper");
		}
		const bad = await installMacosBundle(carried, haroDir, validates);
		assert !bad.ok;
		assert bad.error.includes("signature check"), `expected signature error: ${bad.error}`;
		assert versionIn(haroDir) == "v1", `active must be unchanged: ${versionIn(haroDir)}`;
		const _gone = removeAll(root);
	}

	test "a bin entry publish failure rolls back the swap; active bundle is preserved" {
		const root = join(tmpDir(), `haro-si-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		const binDir = join(haroDir, BIN_SUBDIR);
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v1");
		const first = await installMacosBundle(carried, haroDir, validates);
		assert first.ok, first.ok ? "" : first.error;
		await writeFakeBundle(join(carried, BUNDLE_SUBPATH), "v2");
		if (!chmod(binDir, 0o555).ok) { throw new Error("cannot chmod binDir"); }
		const bad = await installMacosBundle(carried, haroDir, validates);
		if (!chmod(binDir, 0o755).ok) { throw new Error("cannot restore binDir"); }
		assert !bad.ok;
		assert bad.error.includes("cannot publish"), `expected publish error: ${bad.error}`;
		assert versionIn(haroDir) == "v1", `active must be restored: ${versionIn(haroDir)}`;
		const _gone = removeAll(root);
	}
}

when (!macos && !windows) {
	async function writeFakePlainExe(carried: string): Promise<void> {
		const exe = join(carried, "haro-server");
		if (!ensureDir(carried).ok) { throw new Error(`cannot create ${carried}`); }
		const copied = await run(["/bin/cp", "-f", "/bin/true", exe]);
		if (!copied.ok || copied.value.code != 0) { throw new Error(`cp failed: ${copied.ok ? copied.value.err : copied.error}`); }
		if (!chmod(exe, 0o755).ok) { throw new Error(`chmod failed at ${exe}`); }
	}

	async function plainValidates(stagedExe: string): Promise<boolean> {
		const ran = await run([stagedExe]);
		return ran.ok && ran.value.code == 0;
	}

	function plainBinPath(haroDir: string): string {
		return join(join(haroDir, BIN_SUBDIR), BIN_ENTRY);
	}

	function plainRetainedCount(haroDir: string): int32 {
		const versionsDir = join(haroDir, VERSIONS_SUBDIR);
		const slots = readDir(versionsDir);
		let count: int32 = 0;
		for (const slot of slots) {
			const name = slot.length > 0 && slot[slot.length - 1] == "/" ? slot.slice(0, slot.length - 1) : slot;
			if (exists(join(join(versionsDir, name), "haro-server"))) { count += 1; }
		}
		return count;
	}

	test "first plain install creates the canonical bin entry" {
		const root = join(tmpDir(), `haro-pi-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		const r = await installPlainServer(carried, haroDir, plainValidates);
		assert r.ok, r.ok ? "" : r.error;
		assert r.value == plainBinPath(haroDir), r.value;
		assert exists(plainBinPath(haroDir));
		const _gone = removeAll(root);
	}

	test "repeated plain installs retain all prior images; bin entry exists after each" {
		const root = join(tmpDir(), `haro-pi-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		const r1 = await installPlainServer(carried, haroDir, plainValidates);
		assert r1.ok, r1.ok ? "" : r1.error;
		const r2 = await installPlainServer(carried, haroDir, plainValidates);
		assert r2.ok, r2.ok ? "" : r2.error;
		assert r2.value == r1.value, `bin path must be stable: ${r1.value} vs ${r2.value}`;
		assert plainRetainedCount(haroDir) == 2, `expected 2 retained images after 2 installs; got ${plainRetainedCount(haroDir)}`;
		const _gone = removeAll(root);
	}

	test "a failed plain validation leaves the bin entry unchanged" {
		const root = join(tmpDir(), `haro-pi-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		const first = await installPlainServer(carried, haroDir, plainValidates);
		assert first.ok, first.ok ? "" : first.error;
		const alwaysFail = async (_exe: string): Promise<boolean> => false;
		const bad = await installPlainServer(carried, haroDir, alwaysFail);
		assert !bad.ok;
		assert exists(plainBinPath(haroDir));
		const _gone = removeAll(root);
	}

	test "installing from a source with no haro-server returns an error without creating bin entry" {
		const root = join(tmpDir(), `haro-pi-${Date.now()}`);
		const haroDir = join(root, "haro");
		const r = await installPlainServer(join(root, "empty"), haroDir, plainValidates);
		assert !r.ok;
		assert !exists(plainBinPath(haroDir));
		const _gone = removeAll(root);
	}

	test "concurrent plain installs to the same haroDir serialize; both complete" {
		const root = join(tmpDir(), `haro-pi-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		let concurrent: int32 = 0;
		let peaked: int32 = 0;
		const tracking = async (_exe: string): Promise<boolean> => {
			concurrent += 1;
			if (concurrent > peaked) { peaked = concurrent; }
			await sleepAsync(50);
			concurrent -= 1;
			return true;
		};
		const a = installPlainServer(carried, haroDir, tracking);
		const b = installPlainServer(carried, haroDir, tracking);
		const results = await Promise.all([a, b]);
		assert results[0].ok, results[0].ok ? "" : results[0].error;
		assert results[1].ok, results[1].ok ? "" : results[1].error;
		assert peaked == 1, `concurrent peak was ${peaked}, expected 1 (serialized)`;
		const _gone = removeAll(root);
	}

	test "a throwing validator releases the plain install lock so a subsequent install can proceed" {
		const root = join(tmpDir(), `haro-pi-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		let threw = false;
		try {
			await installPlainServer(carried, haroDir, async (_exe: string): Promise<boolean> => {
				throw new Error("validator threw intentionally");
			});
		} catch (_) {
			threw = true;
		}
		assert threw;
		const r = await installPlainServer(carried, haroDir, plainValidates);
		assert r.ok, r.ok ? "" : r.error;
		const _gone = removeAll(root);
	}

	test "plain publication failure leaves the prior canonical executable usable" {
		const root = join(tmpDir(), `haro-publish-${Date.now()}`);
		defer removeAll(root);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		const first = await installPlainServer(carried, haroDir, plainValidates);
		assert first.ok, first.ok ? "" : first.error;
		const prior = realpath(first.value);
		const binDir = join(haroDir, BIN_SUBDIR);
		defer chmod(binDir, 0o755);
		assert chmod(binDir, 0o555).ok;
		const failed = await installPlainServer(carried, haroDir, plainValidates);
		assert !failed.ok && failed.error.includes("cannot publish");
		assert realpath(first.value) == prior;
		const ran = await run([first.value]);
		assert ran.ok && ran.value.code == 0;
		assert plainRetainedCount(haroDir) == 1;
	}

	test "same-label plain replacement keeps the old executable and activates the new image in a UTF-8 home" {
		const root = join(tmpDir(), `haro-rebuilt-${Date.now()}`);
		defer removeAll(root);
		const carried = join(root, "carried");
		const haroDir = join(root, "đường dẫn/.haro");
		await writeFakePlainExe(carried);
		assert writeFile(join(carried, "version"), "same-build").ok;
		const first = await installPlainServer(carried, haroDir, plainValidates);
		assert first.ok, first.ok ? "" : first.error;
		const prior = realpath(first.value);
		const copied = await run(["/bin/cp", "/bin/false", join(carried, "haro-server")]);
		assert copied.ok && copied.value.code == 0;
		const second = await installPlainServer(carried, haroDir,
			async (exe: string): Promise<boolean> => (await run([exe])).ok);
		assert second.ok, second.ok ? "" : second.error;
		assert first.value == second.value;
		assert realpath(second.value) != prior;
		const old = await run([prior]);
		const latest = await run([second.value]);
		assert old.ok && old.value.code == 0;
		assert latest.ok && latest.value.code == 1;
		assert plainRetainedCount(haroDir) == 2;
	}

	test "plain install stages the entire carried payload beside the executable" {
		const root = join(tmpDir(), `haro-payload-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		await writeFakePlainExe(carried);
		const resourceFiles = ["assets/shell/probe", "assets/haro/probe", "metascript/std/probe"];
		for (const f of resourceFiles) {
			const p = join(carried, f);
			if (!ensureDir(dirname(p)).ok || !writeFile(p, "resource-marker").ok) {
				throw new Error(`cannot write resource ${f}`);
			}
		}
		const r = await installPlainServer(carried, haroDir, plainValidates);
		assert r.ok, r.ok ? "" : r.error;
		const slot = dirname(realpath(r.value));
		let retained: int32 = 0;
		for (const f of resourceFiles) { if (exists(join(slot, f))) { retained += 1; } }
		assert retained == resourceFiles.length as int32,
			`installed resources=${retained}, expected=${resourceFiles.length}: slot=${slot}`;
		const _gone = removeAll(root);
	}
}

when (windows) {
	import { copyFile } from "std/fs";
	import { env, spawn } from "std/process";
	import { localEntry } from "../server/paths";
	import { installWindowsServer } from "./serverInstall";

	// The command interpreter stands in for the server: it is a program every
	// Windows has, and it stays running while its input is open.
	function carriedServer(carried: string, version: string): void {
		const shell = env.get("ComSpec");
		const made = ensureDir(join(carried, "assets")).ok &&
			copyFile(shell, join(carried, localEntry())).ok &&
			writeFile(join(carried, "assets/version"), version).ok;
		if (!made) { throw new Error(`cannot make a server at ${carried}`); }
	}

	function versionBeside(exe: string): string {
		const said = readFile(join(dirname(exe), "assets/version"));
		return said.ok ? said.value : said.error.message;
	}

	test "a Windows install turns to the new version while the old one still runs, and a refused one changes nothing" {
		const root = join(tmpDir(), `haro-si-đường dẫn-${Date.now()}`);
		const carried = join(root, "carried");
		const haroDir = join(root, "haro");
		const works = async (_exe: string): Promise<boolean> => true;
		carriedServer(carried, "one");
		const first = await installWindowsServer(carried, haroDir, works);
		assert first.ok, first.ok ? "" : first.error;
		assert first.value == join(join(haroDir, BIN_SUBDIR), localEntry());
		assert versionBeside(first.value) == "one", versionBeside(first.value);
		const running = spawn(first.value, ["/d", "/c", "set /p line="]);
		assert running.ok, running.ok ? "" : running.error.message;
		carriedServer(carried, "two");
		const second = await installWindowsServer(carried, haroDir, works);
		assert second.ok, second.ok ? "" : second.error;
		assert second.value == first.value;
		assert versionBeside(second.value) == "two", versionBeside(second.value);
		assert !running.value.wait(0).ok, "the old one still runs";
		running.value.closeStdin();
		assert running.value.wait(10000).ok;
		carriedServer(carried, "three");
		const bad = async (_exe: string): Promise<boolean> => false;
		const refused = await installWindowsServer(carried, haroDir, bad);
		assert !refused.ok;
		assert versionBeside(first.value) == "two", versionBeside(first.value);
		assert readDir(join(haroDir, VERSIONS_SUBDIR)).length == 2;
		const gone = removeAll(root);
		assert gone.ok, gone.ok ? "" : gone.error.message;
	}
}
