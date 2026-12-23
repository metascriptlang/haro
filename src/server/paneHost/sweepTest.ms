import { pid } from "std/process";

when (!windows) {
	import { environOf } from "../../pty/processes";

	test "a process's environment is read whole, apart from its arguments" {
		const entries = environOf(pid);
		assert entries.some((e: string): boolean => e.startsWith("PATH=")),
			`${entries.length} entries`;
		assert entries.every((e: string): boolean => e.includes("="));
	}
}

// Only Linux shows the environment of the system's own programs.
when (linux) {
	import { chmod, copyFile, ensureDir, removeAll } from "std/fs";
	import { join } from "std/fs/path";
	import { tmpDir } from "std/os";
	import { ChildProcess, env, spawn } from "std/process";
	import { LiveProcess, liveProcesses } from "../../pty/processes";
	import { members, scopeOf, sweep } from "./sweep";

	const DEAF = "trap '' HUP TERM; env -u HARO_SCOPE sleep 30; :";
	const WAIT_MS: float64 = 5000;

	function carrying(program: string, scope: string, script: string): ChildProcess {
		const started = spawn(program, ["-c", script], {
			env: { PATH: env.get("PATH"), HARO_SCOPE: scope },
			ownProcessGroup: true,
		});
		if (!started.ok) { throw new Error(started.error.message); }
		return started.value;
	}

	async function found(scope: string, count: int32): Promise<int32[]> {
		const deadline = performance.now() + WAIT_MS;
		let pids = members([scope]);
		while (pids.length != count && performance.now() < deadline) {
			await sleepAsync(10);
			pids = members([scope]);
		}
		return pids;
	}

	test "a sweep ends what carries the scope and what it started without it, and nothing of another scope" {
		const holder = `/tmp/haro-sweep-${pid}.sock`;
		const mine = scopeOf(holder, 1);
		const other = scopeOf(holder, 11);
		const swept = carrying("/bin/sh", mine, DEAF);
		const spared = carrying("/bin/sh", other, DEAF);
		try {
			assert (await found(mine, 2)).includes(swept.pid);
			assert (await found(other, 2)).includes(spared.pid);
			await sweep([mine]);
			assert members([mine]).length == 0, "a deaf program outlived the sweep";
			assert members([other]).length == 2, "the sweep reached another terminal";
		} finally {
			await sweep([mine, other]);
			swept.close();
			spared.close();
		}
	}

	test "a server started in a swept terminal lives on, and so does what it runs" {
		const dir = join(tmpDir(), `haro-sweep-${pid}`);
		const server = join(dir, "haro-server");
		assert ensureDir(dir).ok && copyFile("/bin/sh", server).ok &&
			chmod(server, 0o755).ok;
		const scope = scopeOf(server, 1);
		const terminal = carrying("/bin/sh", scope, `${server} -c 'sleep 30; :'; :`);
		try {
			const deadline = performance.now() + WAIT_MS;
			const serves = (p: LiveProcess): boolean =>
				p.name == "haro-server" && p.parent == terminal.pid;
			while (!liveProcesses().some(serves)) {
				assert performance.now() < deadline, "the server did not start";
				await sleepAsync(10);
			}
			assert members([scope]).join(",") == `${terminal.pid}`,
				"what a server runs counts as the terminal's";
		} finally {
			const _killed = terminal.kill();
			terminal.close();
			const _removed = removeAll(dir);
		}
	}
}
