import { SIGHUP_NUMBER, SIGKILL_NUMBER, SIGTERM_NUMBER } from "../holderLink";

export interface StopStep {
	signal: int32;
	waitMs: float64;
}

export const STOP_LADDER: StopStep[] = [
	{ signal: SIGHUP_NUMBER, waitMs: 500 },
	{ signal: SIGTERM_NUMBER, waitMs: 500 },
	{ signal: SIGKILL_NUMBER, waitMs: 2000 },
];

export const SCOPE_ENV = "HARO_SCOPE";

export function scopeOf(holder: string, pane: uint32): string {
	return `${holder}#${pane}`;
}

when (windows) {
	// A terminal's job object ends everything in it once its holder is gone.
	export async function sweep(scopes: string[]): Promise<void> {}
} else {
	import { LiveProcess, environOf, liveProcesses } from "../../pty/processes";

	@include("signal.h");
	@include("unistd.h");

	extern function kill(pid: int32, signal: int32): int32;
	extern function getpid(): int32;

	const SERVER_NAME = "haro-server";
	const POLL_MS: int32 = 25;

	function withDescendants(
		roots: Set<int32>,
		live: LiveProcess[],
	): Set<int32> {
		const all = new Set<int32>([...roots]);
		let before = -1;
		while (all.size != before) {
			before = all.size;
			for (const p of live) {
				if (all.has(p.parent)) { all.add(p.pid); }
			}
		}
		return all;
	}

	// Who carries one of the scopes, and what they started: macOS hides the
	// environment of its own programs, never their parent. A haro-server and all
	// it runs are left out, since a terminal may have started one.
	export function members(scopes: string[]): int32[] {
		if (scopes.length == 0) { return []; }
		const live = liveProcesses();
		const servers = new Set<int32>();
		for (const p of live) {
			if (p.name == SERVER_NAME) { servers.add(p.pid); }
		}
		const spared = withDescendants(servers, live);
		spared.add(getpid());
		const entries = scopes.map((s: string): string => `${SCOPE_ENV}=${s}`);
		const carriers = new Set<int32>();
		for (const p of live) {
			if (!spared.has(p.pid) && environOf(p.pid).some(
				(entry: string): boolean => entries.includes(entry),
			)) { carriers.add(p.pid); }
		}
		return [...withDescendants(carriers, live)].filter(
			(pid: int32): boolean => !spared.has(pid),
		);
	}

	// Hangs up, terminates, then kills what still carries the scopes, looking
	// again before each step, because they may fork.
	export async function sweep(scopes: string[]): Promise<void> {
		for (const step of STOP_LADDER) {
			const pids = members(scopes);
			if (pids.length == 0) { return; }
			for (const pid of pids) { const _sent = kill(pid, step.signal); }
			const deadline = performance.now() + step.waitMs;
			while (performance.now() < deadline &&
				pids.some((pid: int32): boolean => kill(pid, 0) == 0)) {
				await sleepAsync(POLL_MS);
			}
		}
	}
}
