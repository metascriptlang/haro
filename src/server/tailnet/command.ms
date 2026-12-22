import {
	ChildProcess,
	ChildStream,
	ExitStatus,
	ProcessError,
	ProcessErrorKind,
	spawn as spawnProcess,
} from "std/process";
import { TailnetError, TailnetFault, failure } from "./identity";

const POLL_MS: int32 = 5;

// macOS starts a window from Finder or the Dock with
// PATH=/usr/bin:/bin:/usr/sbin:/sbin, which holds no Tailscale CLI.
export function installedClis(): string[] {
	when (macos) {
		return [
			"tailscale",
			"/Applications/Tailscale.app/Contents/MacOS/Tailscale",
			"/opt/homebrew/bin/tailscale",
			"/usr/local/bin/tailscale",
		];
	} else when (windows) {
		return ["tailscale", "C:\\Program Files\\Tailscale\\tailscale.exe"];
	} else {
		return ["tailscale"];
	}
}

function processFailure(e: ProcessError): TailnetError {
	return match (e.kind) {
		ProcessErrorKind.Timeout => failure(TailnetFault.Timeout, e.message),
		_ => failure(TailnetFault.CliFailed, e.message),
	};
}

function msLeft(deadline: float64): int32 {
	return Math.max(0, deadline - performance.now()) as int32;
}

function drain(
	child: ChildProcess,
	stream: ChildStream,
	deadline: float64,
): Result<string, TailnetError> {
	let text = "";
	while (true) {
		const got = child.read(stream, msLeft(deadline));
		if (!got.ok) {
			return Result.err(processFailure(got.error));
		}
		if (got.value.ended) {
			return Result.ok(text);
		}
		text += got.value.data;
	}
}

function outcome(
	child: ChildProcess,
	out: Result<string, TailnetError>,
	errors: Result<string, TailnetError>,
	status: Result<ExitStatus, ProcessError> | null,
): Result<string, TailnetError> {
	child.close();
	if (!out.ok) {
		return Result.err(out.error);
	}
	if (!errors.ok) {
		return Result.err(errors.error);
	}
	if (status === null) {
		return Result.err(failure(TailnetFault.CliFailed, "no status"));
	}
	if (!status.ok) {
		return Result.err(processFailure(status.error));
	}
	const code = status.value.code;
	if (code != 0 || status.value.signal != 0) {
		const said = errors.value.trim();
		return Result.err(
			failure(
				TailnetFault.CliFailed,
				said != "" ? said : `${child.command} exited with ${code}`,
			),
		);
	}
	return Result.ok(out.value);
}

function collect(
	child: ChildProcess,
	timeoutMs: int32,
): Result<string, TailnetError> {
	const deadline = performance.now() + timeoutMs;
	const out = drain(child, ChildStream.Stdout, deadline);
	const errors = drain(child, ChildStream.Stderr, deadline);
	const status = out.ok && errors.ok ? child.wait(msLeft(deadline)) : null;
	return outcome(child, out, errors, status);
}

function waiting(e: ProcessError, deadline: float64): boolean {
	return e.kind == ProcessErrorKind.Timeout && msLeft(deadline) > 0;
}

// Polled, not run in spawn: an awaited spawn holds the event loop
// (compiler card 2026-11-05-await-of-a-spawn-handle-blocks-the-event-loop).
async function drainPolled(
	child: ChildProcess,
	stream: ChildStream,
	deadline: float64,
): Promise<Result<string, TailnetError>> {
	let text = "";
	while (true) {
		const got = child.read(stream, 0);
		if (!got.ok) {
			if (!waiting(got.error, deadline)) {
				return Result.err(processFailure(got.error));
			}
			await sleepAsync(POLL_MS);
		} else if (got.value.ended) {
			return Result.ok(text);
		} else {
			text += got.value.data;
		}
	}
}

async function waitPolled(
	child: ChildProcess,
	deadline: float64,
): Promise<Result<ExitStatus, ProcessError>> {
	while (true) {
		const status = child.wait(0);
		if (status.ok || !waiting(status.error, deadline)) {
			return status;
		}
		await sleepAsync(POLL_MS);
	}
}

async function collectPolled(
	child: ChildProcess,
	timeoutMs: int32,
): Promise<Result<string, TailnetError>> {
	const deadline = performance.now() + timeoutMs;
	const out = await drainPolled(child, ChildStream.Stdout, deadline);
	const errors = await drainPolled(child, ChildStream.Stderr, deadline);
	const status = out.ok && errors.ok ? await waitPolled(child, deadline) : null;
	return outcome(child, out, errors, status);
}

function started(
	programs: Readonly<string[]>,
	args: string[],
): Result<ChildProcess, TailnetError> {
	for (const program of programs) {
		const child = spawnProcess(program, args);
		if (child.ok) {
			return Result.ok(child.value);
		}
		if (child.error.kind != ProcessErrorKind.NotFound) {
			return Result.err(failure(TailnetFault.CliFailed, child.error.message));
		}
	}
	return Result.err(
		failure(
			TailnetFault.CliMissing,
			`no Tailscale CLI found: tried ${programs.join(", ")}`,
		),
	);
}

export function runCli(
	programs: Readonly<string[]>,
	args: string[],
	timeoutMs: int32,
): Result<string, TailnetError> {
	return collect(try started(programs, args), timeoutMs);
}

export async function runCliPolled(
	programs: Readonly<string[]>,
	args: string[],
	timeoutMs: int32,
): Promise<Result<string, TailnetError>> {
	const child = try started(programs, args);
	return await collectPolled(child, timeoutMs);
}
