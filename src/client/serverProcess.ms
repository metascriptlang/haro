import { ChildStream, ProcessErrorKind, spawn } from "std/process";

export struct Ran {
	code: int32;
	out: string;
	err: string;
}

const MAX_OUTPUT_BYTES: int32 = 4 * 1024 * 1024;
const DEFAULT_TIMEOUT_MS: int32 = 30000;

export async function run(
	args: string[],
	timeoutMs: int32 = DEFAULT_TIMEOUT_MS,
): Promise<Result<Ran, string>> {
	if (args.length == 0) { return Result.err("run: no command"); }
	if (timeoutMs <= 0) { return Result.err("run: timeout must be positive"); }
	const began = performance.now();
	const started = spawn(args[0], args.slice(1));
	if (!started.ok) { return Result.err(started.error.message); }
	const child = started.value;
	child.closeStdin();
	let out = "";
	let err = "";
	let outDone = false;
	let errDone = false;
	try {
		while (!outDone || !errDone) {
			if (performance.now() - began >= timeoutMs) {
				return Result.err(`run: ${args[0]} timed out after ${timeoutMs} ms`);
			}
			if (!outDone) {
				const got = child.read(ChildStream.Stdout, 0);
				if (got.ok) {
					out += got.value.data;
					if (got.value.ended) { outDone = true; }
				} else if (got.error.kind != ProcessErrorKind.Timeout) {
					return Result.err(got.error.message);
				}
			}
			if (!errDone) {
				const got = child.read(ChildStream.Stderr, 0);
				if (got.ok) {
					err += got.value.data;
					if (got.value.ended) { errDone = true; }
				} else if (got.error.kind != ProcessErrorKind.Timeout) {
					return Result.err(got.error.message);
				}
			}
			if (out.byteLength + err.byteLength > MAX_OUTPUT_BYTES) {
				return Result.err(`run: output exceeds ${MAX_OUTPUT_BYTES} byte limit`);
			}
			if (!outDone || !errDone) { await sleepAsync(1); }
		}
		let status = child.wait(0);
		while (!status.ok && status.error.kind == ProcessErrorKind.Timeout) {
			if (performance.now() - began >= timeoutMs) {
				return Result.err(`run: ${args[0]} timed out after ${timeoutMs} ms`);
			}
			await sleepAsync(1);
			status = child.wait(0);
		}
		if (!status.ok) { return Result.err(status.error.message); }
		return Result.ok({ code: status.value.code as int32, out, err });
	} finally {
		child.close();
	}
}

when (!windows) {
	class TickClock { ticks: int32 = 0; }

	test "run preserves UTF-8 multi-byte sequences in command output" {
		const want = "đường dẫn";
		const r = await run(["/bin/sh", "-c", `printf '%s' '${want}'`]);
		assert r.ok, r.ok ? "" : r.error;
		assert r.value.out == want, `expected=${want}, actual=${r.value.out}`;
	}

	test "run yields to the event loop during a long-running command" {
		const clock = new TickClock();
		const timer = setTimeout((): void => { clock.ticks += 1; }, 1);
		const r = await run(["/bin/sh", "-c", "sleep 0.1; printf done"]);
		clearTimeout(timer);
		assert r.ok, r.ok ? "" : r.error;
		assert clock.ticks > 0, `timer did not fire during command (ticks=${clock.ticks})`;
	}

	test "run propagates a non-zero exit code" {
		const r = await run(["/bin/sh", "-c", "exit 7"]);
		assert r.ok, r.ok ? "" : r.error;
		assert r.value.code == 7, `expected code=7, got ${r.value.code}`;
	}

	test "run returns an error for a non-existent command" {
		const r = await run(["/no/such/command"]);
		assert !r.ok, "expected error for missing command";
	}

	test "run bounds a command that outlives its deadline" {
		const r = await run(["/bin/sh", "-c", "exec sleep 0.1"], 20);
		assert !r.ok, "command exceeded its deadline but returned success";
		assert r.error.includes("timed out"), r.error;
	}

	test "run bounds a child after it closes both output pipes" {
		const r = await run([
			"/bin/sh", "-c", "exec 1>&- 2>&-; exec sleep 0.1",
		], 20);
		assert !r.ok, "waiting for exit ignored the command deadline";
		assert r.error.includes("timed out"), r.error;
	}

	test "run refuses a non-positive timeout before spawning" {
		const r = await run(["/bin/true"], 0);
		assert !r.ok && r.error.includes("timeout must be positive");
	}

	test "run bounds stderr as well as stdout" {
		const r = await run([
			"/bin/sh", "-c", `head -c ${MAX_OUTPUT_BYTES + 1} /dev/zero >&2`,
		]);
		assert !r.ok, "stderr exceeded its limit but returned success";
		assert r.error.includes("byte limit"), r.error;
	}
}
