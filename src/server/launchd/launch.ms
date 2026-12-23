when (macos) {
	import {
		appendFile,
		chmod,
		mkdirExclusive,
		remove,
		removeAll,
		writeFileExclusive,
	} from "std/fs";
	import { join } from "std/fs/path";
	import { cwd, env, execPath } from "std/process";
	import { append } from "../../pty/bytes";
	import { Connection, connectToUnix, listenUnix } from "../transport";
	import { detachExec } from "./exec";
	import {
		Inherited,
		capture,
		framed,
		restore,
		unframed,
	} from "./inherited";
	import { DETACH_ENV, SENTINEL, jobLabel, jobState, plist } from "./job";
	import { launchctlWithin } from "./launchctl";
	import { jobDir, removeAbandonedDirs, removeFinishedJobs } from "./leftovers";

	@include("sys/stat.h");
	@include("unistd.h");

	extern function getuid(): uint32;
	extern function getpid(): int32;
	extern function getppid(): int32;
	extern function umask(mask: uint16): uint16;

	const HANDSHAKE_MS: int32 = 10000;
	const PRINT_MS: int32 = 1000;
	const POLL_MS: int32 = 10;

	class Handshake {
		conn: Connection | null = null;
		got: uint8[] = [];
		closed: boolean = false;
	}

	interface Job {
		dir: string;
		domain: string;
		label: string;
		target: string;
		socket: string;
		loaded: boolean;
	}

	function follow(this shake: Handshake, conn: Connection): void {
		shake.conn = conn;
		conn.start(
			(chunk: uint8[]): void => { shake.got.append(chunk); },
			(_reason): void => { shake.closed = true; },
		);
	}

	async function until(done: () => boolean, pollMs: int32): Promise<boolean> {
		const deadline = Date.now() + HANDSHAKE_MS;
		while (!done()) {
			if (Date.now() >= deadline) { return false; }
			await sleepAsync(pollMs);
		}
		return true;
	}

	function currentUmask(): int32 {
		const mask = umask(0o077);
		const _restored = umask(mask);
		return mask as int32;
	}

	function writtenPlist(
		job: Job,
		exe: string,
		log: string,
	): Result<string, string> {
		const mask = currentUmask();
		if (!appendFile(log, "").ok) { return Result.err(`cannot open ${log}`); }
		const text = try plist({
			label: job.label,
			exe: exe,
			dir: cwd(),
			log: log,
			socket: job.socket,
			umask: mask,
		});
		const file = join(job.dir, "job.plist");
		if (!writeFileExclusive(file, text).ok || !chmod(file, 0o600).ok) {
			return Result.err(`cannot write ${file}`);
		}
		return Result.ok(file);
	}

	async function bootout(job: Job): Promise<Result<string, string>> {
		return await launchctlWithin(["bootout", job.target], HANDSHAKE_MS);
	}

	async function load(job: Job, file: string): Promise<Result<void, string>> {
		const booted = await launchctlWithin(
			["bootstrap", job.domain, file],
			HANDSHAKE_MS,
		);
		const _plistGone = remove(file);
		if (!booted.ok) {
			const _partial = await bootout(job);
			return Result.err(booted.error);
		}
		job.loaded = true;
		return Result.ok(null);
	}

	async function failure(
		job: Job,
		phase: string,
		error: string,
	): Promise<Result<void, string>> {
		const printed = await launchctlWithin(["print", job.target], PRINT_MS);
		const state = printed.ok ? jobState(printed.value) :
			`job state unavailable: ${printed.error}`;
		return Result.err(`${job.target}: ${phase}: ${error}; ${state}`);
	}

	async function handedOver(
		job: Job,
		shake: Handshake,
		inherited: Inherited,
	): Promise<Result<void, string>> {
		const kicked = await launchctlWithin(
			["kickstart", job.target],
			HANDSHAKE_MS,
		);
		if (!kicked.ok) { return await failure(job, "kickstart", kicked.error); }
		const _dialed = await until((): boolean => shake.conn !== null, POLL_MS);
		const conn = shake.conn;
		if (conn === null) {
			return await failure(
				job,
				"waiting for detach connection",
				"no detach connection within 10 s (the target may be an older binary)",
			);
		}
		const _removed = try await bootout(job);
		job.loaded = false;
		const _sent = conn.send(framed(JSON.stringify(inherited).asBytes()));
		const _answered = await until(
			(): boolean => shake.got.length > 0 || shake.closed,
			POLL_MS,
		);
		conn.close();
		return shake.got.length > 0 ? Result.ok(null) : Result.err(
			`${job.target}: waiting for inherited-state acknowledgement (job removed)`,
		);
	}

	async function run(
		job: Job,
		exe: string,
		log: string,
		shake: Handshake,
		inherited: Inherited,
	): Promise<Result<void, string>> {
		const file = try writtenPlist(job, exe, log);
		try await load(job, file);
		return await handedOver(job, shake, inherited);
	}

	// Starts `exe <args>` through a one-shot launchd job, so the server leaves
	// the launching app's process coalition, which macOS ends when that app
	// quits; holders it starts inherit its coalition.
	export async function launchThroughLaunchd(
		exe: string,
		args: string[],
		log: string,
		say: (line: string) => void,
	): Promise<Result<void, string>> {
		const inherited = try capture(args);
		const nowMs = Date.now();
		const domain = `gui/${getuid()}`;
		await removeFinishedJobs(domain, nowMs, say);
		removeAbandonedDirs(nowMs, say);
		const dir = jobDir(getpid(), nowMs);
		if (!mkdirExclusive(dir).ok || !chmod(dir, 0o700).ok) {
			return Result.err(`cannot create ${dir}`);
		}
		const label = jobLabel(getpid(), nowMs);
		const job: Job = {
			dir: dir,
			domain: domain,
			label: label,
			target: `${domain}/${label}`,
			socket: join(dir, "ready"),
			loaded: false,
		};
		const shake = new Handshake();
		const listened = listenUnix(job.socket, {
			accepted: (c: Connection): void => {
				if (shake.conn !== null) {
					c.close();
				} else {
					shake.follow(c);
				}
			},
			failed: (): void => {},
		});
		if (!listened.ok) {
			const _gone = removeAll(dir);
			return Result.err(`cannot listen at ${job.socket}`);
		}
		const outcome = await run(job, exe, log, shake, inherited);
		listened.value.close();
		if (job.loaded) { const _out = await bootout(job); }
		const _gone = removeAll(dir);
		return outcome;
	}

	// The launchd job's process: fork, let the job's own process end, and exec
	// the child afresh in a new session, so it starts with no state the fork
	// left half-initialised.
	export function detachFromJob(socket: string): string {
		const _gone = env.delete(DETACH_ENV);
		const failed = detachExec([execPath, SENTINEL, socket]);
		return `detaching from the launchd job failed (${failed})`;
	}

	function adopted(shake: Handshake): Result<string[], string> {
		const payload = unframed(shake.got);
		if (payload === null) {
			return Result.err("the launcher sent no inherited state");
		}
		const parsed = JSON.parse<Inherited>(payload.asString());
		if (!parsed.ok) {
			return Result.err(`unreadable inherited state: ${parsed.error}`);
		}
		try restore(parsed.value);
		return Result.ok(parsed.value.args);
	}

	export async function receiveFromLauncher(
		socket: string,
	): Promise<Result<string[], string>> {
		if (!(await until((): boolean => getppid() == 1, 1))) {
			return Result.err("the launcher did not exit");
		}
		const dialed = await connectToUnix(socket, HANDSHAKE_MS);
		if (!dialed.ok) {
			return Result.err(`cannot reach the launcher at ${socket}`);
		}
		const conn = dialed.value;
		const shake = new Handshake();
		shake.follow(conn);
		const _sent = await until(
			(): boolean => unframed(shake.got) !== null || shake.closed,
			POLL_MS,
		);
		const args = adopted(shake);
		if (!args.ok) {
			conn.close();
			return args;
		}
		let acked = false;
		const _queued = conn.send([1]);
		conn.whenIdle((): void => { acked = true; });
		const _delivered = await until((): boolean => acked || shake.closed, 1);
		conn.close();
		return args;
	}

	export function launchdUsable(): boolean {
		return env.get("SSH_CONNECTION") == "";
	}
}
