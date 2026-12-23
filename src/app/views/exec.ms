import { readDir } from "std/fs";
import { cwd, env, envPairs, platform } from "std/process";
import { findProgram } from "std/process/lookup";
import { runPolled } from "../../process/polled";

const EXEC_TIMEOUT_MS: int32 = 30000;
const EXEC_TIMEOUT_CAP_MS: int32 = 600000;
const EXEC_OUTPUT_BYTES: int32 = 8 * 1024 * 1024;
const ENV_TIMEOUT_MS: int32 = 10000;
const ENV_BYTES: int32 = 1024 * 1024;
const RESUMED_AGENTS: string[] = ["claude", "codex", "agy", "opencode", "pi"];

export struct ExecRequest {
	command: string;
	args: string[];
	cwd: string;
	timeout: int32;
}

export struct ExecResult {
	code: int64;
	stdout: string;
	stderr: string;
}

when (windows) {
	async function userEnvironment(): Promise<
		Result<Map<string, string>, string>
	> {
		return Result.ok(envPairs());
	}

	function searchPath(variables: Map<string, string>): string {
		return env.get("PATH");
	}
} else {
	let captured: Map<string, string> | null = null;

	async function userEnvironment(): Promise<
		Result<Map<string, string>, string>
	> {
		const known = captured;
		if (known !== null) {
			return Result.ok(known);
		}
		const shell = env.get("SHELL") != "" ? env.get("SHELL") : "/bin/sh";
		const ran = await runPolled(
			shell,
			["-l", "-i", "-c", "env -0"],
			{},
			ENV_TIMEOUT_MS,
			ENV_BYTES,
		);
		if (ran.error != "" || ran.code != 0) {
			const why = ran.error != "" ? ran.error : ran.stderr.trim();
			return Result.err(
				`the login environment from ${shell} could not be read: ${why}`,
			);
		}
		const variables = new Map<string, string>();
		for (const pair of ran.stdout.split("\u{0}")) {
			const at = pair.indexOf("=");
			if (at > 0) {
				variables.set(pair.slice(0, at), pair.slice(at + 1));
			}
		}
		captured = variables;
		return Result.ok(variables);
	}

	function searchPath(variables: Map<string, string>): string {
		return variables.get("PATH") ?? "";
	}
}

function located(
	command: string,
	variables: Map<string, string>,
): Result<string, string> {
	const onWindows = platform == "windows";
	if (command.includes("/") || (onWindows && command.includes("\\"))) {
		return Result.ok(command);
	}
	const path = searchPath(variables);
	const found = findProgram(command, onWindows, path);
	return found != ""
		? Result.ok(found)
		: Result.err(`${command} is not on the login PATH (${path})`);
}

export async function execFor(
	request: ExecRequest,
): Promise<Result<ExecResult, string>> {
	if (request.timeout < 0) {
		return Result.err(`exec timeout ${request.timeout} ms is negative`);
	}
	const timeout =
		request.timeout == 0
			? EXEC_TIMEOUT_MS
			: Math.min(request.timeout, EXEC_TIMEOUT_CAP_MS);
	const variables = try await userEnvironment();
	const program = try located(request.command, variables);
	const environment: Record<string, string> = {};
	for (const [key, value] of variables) {
		environment[key] = value;
	}
	const ran = await runPolled(
		program,
		request.args,
		{ cwd: request.cwd == "" ? undefined : request.cwd, env: environment },
		timeout as int32,
		EXEC_OUTPUT_BYTES,
	);
	if (ran.error != "") {
		return Result.err(ran.error);
	}
	return Result.ok({ code: ran.code, stdout: ran.stdout, stderr: ran.stderr });
}

export struct KnownAgent {
	agent: string;
	run: string[];
	installed: boolean;
}

export async function knownAgentsFor(): Promise<Result<KnownAgent[], string>> {
	const variables = try await userEnvironment();
	return Result.ok(
		RESUMED_AGENTS.map(
			(agent: string): KnownAgent => ({
				agent: agent,
				run: [agent],
				installed: located(agent, variables).ok,
			}),
		),
	);
}

test "exec runs a program on the login PATH in a folder and returns its streams and code" {
	const ran = await execFor({
		command: "sh",
		args: ["-c", "pwd; echo err 1>&2; exit 4"],
		cwd: "/",
		timeout: 0,
	});
	assert ran.ok &&
		ran.value.stdout == (platform == "windows" ? "/c\n" : "/\n") &&
		ran.value.stderr == "err\n" &&
		ran.value.code == 4, ran.ok
		? `${ran.value.stdout}|${ran.value.stderr}|${ran.value.code}`
		: ran.error;
}

test "exec refuses a program it cannot find, a negative timeout, and caps a long one" {
	const missing = await execFor({
		command: "no-such-haro-program",
		args: [],
		cwd: "",
		timeout: 0,
	});
	assert !missing.ok &&
		missing.error.includes("not on the login PATH"), missing.ok
		? "ran"
		: missing.error;
	const negative = await execFor({
		command: "sh",
		args: [],
		cwd: "",
		timeout: -1,
	});
	assert !negative.ok && negative.error.includes("negative"), negative.ok
		? "ran"
		: negative.error;
	const slow = await execFor({
		command: "sh",
		args: ["-c", "sleep 5"],
		cwd: "",
		timeout: 50,
	});
	assert !slow.ok && slow.error.includes("did not end within 50 ms"), slow.ok
		? "ran"
		: slow.error;
}

test "known agents are the ones Haro resumes, each saying whether the login PATH has it" {
	const scripts = readDir(`${cwd()}/assets/agents`)
		.filter((entry: string): boolean => entry.endsWith(".sh"))
		.map((entry: string): string => entry.slice(0, entry.length - 3));
	const named = [...RESUMED_AGENTS].sort().join(",");
	assert named == scripts.sort().join(","), named;
	const known = await knownAgentsFor();
	assert known.ok, known.ok ? "" : known.error;
	assert known.value.map((k: KnownAgent): string => k.agent).join(",") ==
		RESUMED_AGENTS.join(","), known.value
		.map((k: KnownAgent): string => k.agent)
		.join(",");
	assert known.value.every(
		(k: KnownAgent): boolean => k.run.length == 1 && k.run[0] == k.agent,
	);
}
