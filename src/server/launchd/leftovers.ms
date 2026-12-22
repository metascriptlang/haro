when (macos) {
	import { encodeHex } from "std/core/encoding";
	import { randomOctets } from "std/crypto/pure/random";
	import { readDirNames, removeAll } from "std/fs";
	import { join } from "std/fs/path";
	import { isStale, staleLabels } from "./job";
	import { launchctlWithin } from "./launchctl";

	@include("errno.h");
	@include("signal.h");
	@include("sys/stat.h");
	@include("unistd.h");

	extern function getuid(): uint32;
	extern function killPid(pid: int32, sig: int32): int32 from "kill";
	extern function lstat(path: cstring, buf: Ptr<void>): int32;
	extern const S_IFMT: uint32 from "S_IFMT";
	extern const S_IFDIR: uint32 from "S_IFDIR";
	extern const errno: int32 from "errno";
	extern const ESRCH: int32 from "ESRCH";

	const LAUNCHCTL_MS: int32 = 10000;
	const JOB_DIR_ROOT = "/tmp";
	const JOB_DIR_PREFIX = "haro-launchd-";
	const JOB_DIR_ID_DIGITS: int32 = 32;
	const STAT_WORDS: int32 = 36;
	const STAT_UID_WORD: int32 = 4;

	export function jobDir(pid: int32, nowMs: float64): string {
		const id = randomOctets(JOB_DIR_ID_DIGITS / 2).encodeHex();
		return `${JOB_DIR_ROOT}/${JOB_DIR_PREFIX}${pid}-${nowMs}-${id}`;
	}

	export async function removeFinishedJobs(
		domain: string,
		nowMs: float64,
		log: (line: string) => void,
	): Promise<void> {
		const list = await launchctlWithin(["list"], LAUNCHCTL_MS);
		if (!list.ok) { return; }
		for (const label of staleLabels(list.value, nowMs)) {
			const target = `${domain}/${label}`;
			const gone = await launchctlWithin(["bootout", target], LAUNCHCTL_MS);
			if (!gone.ok) {
				log(
					`haro server: cannot remove finished launchd job ${target}: ${gone.error}`,
				);
			}
		}
	}

	function ownedDirectory(path: string): boolean {
		const st: uint32[] = [];
		for (let i: int32 = 0; i < STAT_WORDS; i++) { st.push(0); }
		if (lstat(path, st as Span<uint32> as Ptr<void>) != 0) { return false; }
		const mode = st[2] & 0xffff;
		return (mode & S_IFMT) == S_IFDIR && st[STAT_UID_WORD] == getuid();
	}

	export function removeAbandonedDirs(
		nowMs: float64,
		log: (line: string) => void,
	): void {
		const names = readDirNames(JOB_DIR_ROOT);
		if (!names.ok) { return; }
		for (const name of names.value) {
			if (!name.startsWith(JOB_DIR_PREFIX)) { continue; }
			const fields = name.slice(JOB_DIR_PREFIX.length).split("-");
			if (fields.length != 3) { continue; }
			if (fields[2].length != JOB_DIR_ID_DIGITS) { continue; }
			const pid = Number(fields[0]);
			const stamp = Number(fields[1]);
			if (Number.isNaN(pid) || pid <= 0) { continue; }
			if (Number.isNaN(stamp) || !isStale(stamp, nowMs)) { continue; }
			if (killPid(pid as int32, 0) == 0 || errno != ESRCH) { continue; }
			const path = join(JOB_DIR_ROOT, name);
			if (!ownedDirectory(path)) { continue; }
			if (!removeAll(path).ok) {
				log(`haro server: cannot remove abandoned launchd directory ${path}`);
			}
		}
	}
}
