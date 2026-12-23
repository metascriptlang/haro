import { ChildProcess, ChildStream, ProcessErrorKind, SpawnOptions, platform, spawn } from "std/process";

const POLL_MS: int32 = 5;

export struct Polled {
	stdout: string;
	stderr: string;
	code: int64;
	error: string;
}

function failed(error: string): Polled {
	return { stdout: "", stderr: "", code: -1, error: error };
}

function drained(child: ChildProcess, stream: ChildStream): Result<string, string> {
	const read = child.read(stream, 0);
	if (read.ok) { return Result.ok(read.value.data); }
	if (read.error.kind == ProcessErrorKind.Timeout) { return Result.ok(""); }
	return Result.err(read.error.message);
}

// Runs a program to its end on the caller's event loop: both streams are read as they fill, so neither pipe
// blocks the child, and the wait yields between polls instead of holding the thread.
export async function runPolled(
	program: string,
	args: string[],
	options: SpawnOptions,
	timeoutMs: int32,
	limitBytes: int32,
): Promise<Polled> {
	const started = spawn(program, args, options);
	if (!started.ok) { return failed(started.error.message); }
	const child = started.value;
	child.closeStdin();
	const deadline = performance.now() + timeoutMs;
	let stdout = "";
	let stderr = "";
	try {
		while (true) {
			const out = drained(child, ChildStream.Stdout);
			if (!out.ok) { return failed(out.error); }
			const err = drained(child, ChildStream.Stderr);
			if (!err.ok) { return failed(err.error); }
			stdout += out.value;
			stderr += err.value;
			if (stdout.byteLength + stderr.byteLength > limitBytes) {
				const _killed = child.kill();
				return failed(`${program} wrote more than ${limitBytes} bytes`);
			}
			const status = child.wait(0);
			if (status.ok) {
				const restOut = drained(child, ChildStream.Stdout);
				const restErr = drained(child, ChildStream.Stderr);
				return {
					stdout: stdout + (restOut.ok ? restOut.value : ""),
					stderr: stderr + (restErr.ok ? restErr.value : ""),
					code: status.value.signal == 0 ? status.value.code : -1,
					error: "",
				};
			}
			if (status.error.kind != ProcessErrorKind.Timeout) { return failed(status.error.message); }
			if (performance.now() >= deadline) {
				const _killed = child.kill();
				return failed(`${program} did not end within ${timeoutMs} ms`);
			}
			await sleepAsync(POLL_MS);
		}
	} finally {
		child.close();
	}
}

test "a polled run returns both streams and the exit code" {
	const ran = await runPolled("sh", ["-c", "echo out; echo err 1>&2; exit 3"], {}, 5000, 4096);
	assert ran.error == "" && ran.stdout == "out\n" && ran.stderr == "err\n" && ran.code == 3,
		`${ran.error}|${ran.stdout}|${ran.stderr}|${ran.code}`;
}

test "a polled run ends a child that outlives its time or writes past its limit" {
	const slow = await runPolled("sh", ["-c", "sleep 5"], {}, 100, 4096);
	assert slow.code == -1 && slow.error.includes("did not end within 100 ms"), slow.error;
	const loud = await runPolled("sh", ["-c", "yes"], {}, 5000, 1000);
	assert loud.code == -1 && loud.error.includes("more than 1000 bytes"), loud.error;
}

test "a polled run reports a program that cannot start, and runs in the folder it is given" {
	const missing = await runPolled("/no/such/haro/program", [], {}, 1000, 4096);
	assert missing.code == -1 && missing.error != "", missing.error;
	const here = await runPolled("pwd", [], { cwd: "/" }, 1000, 4096);
	assert here.stdout == (platform == "windows" ? "/c\n" : "/\n"), here.stdout;
}
