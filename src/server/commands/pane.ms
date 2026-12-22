import { readBytes } from "std/io";
import { isDir, readDir } from "std/fs";
import { env, execPath, spawn } from "std/process";
import { PANE_ID_ENV, SERVER_BIN_ENV } from "../../controller/ptySpec";
import { PaneId } from "../../workspace/tree";
import { HOOK, Invocation, paneIdOf } from "../cli";
import { askFocus, askForeground, askResume } from "../control";
import { socketPath } from "../transport";
import { resourceRoot } from "./resources";
import { logged } from "./stateLog";

const HOOK_INPUT_BYTES: int32 = 1048576;
const SCRIPT = ".sh";
const SCRIPT_MS: int32 = 10000;

function namedPane(inv: Invocation): Result<PaneId, string> {
	const named = inv.pane;
	if (named !== null) { return Result.ok(named); }
	const given = env.get(PANE_ID_ENV);
	if (given == "") {
		return Result.err(
			`no --pane and no ${PANE_ID_ENV}: ` +
				"run it in a Haro pane or name the pane",
		);
	}
	const parsed = paneIdOf(given);
	return parsed.ok ? parsed : Result.err(`${PANE_ID_ENV}: ${parsed.error}`);
}

function agentsIn(scripts: string): string[] {
	return (isDir(scripts) ? readDir(scripts) : [])
		.filter((entry: string): boolean => entry.endsWith(SCRIPT))
		.map((entry: string): string => entry.slice(0, entry.length - SCRIPT.length))
		.sort();
}

function runScript(args: string[], input: string): Result<int32, string> {
	const started = spawn("sh", args);
	if (!started.ok) { return Result.err(started.error.message); }
	const child = started.value;
	try {
		const _sent = child.write(input, SCRIPT_MS);
		child.closeStdin();
		const ended = child.wait(SCRIPT_MS);
		if (!ended.ok) { return Result.err(ended.error.message); }
		const said = child.takeStderr().trim();
		if (said != "") { logged(said); }
		return Result.ok(ended.value.signal == 0 ? ended.value.code as int32 : 1);
	} finally {
		child.close();
	}
}

export async function focus(inv: Invocation): Promise<int32> {
	const direction = inv.direction;
	if (direction === null) {
		throw new Error("focus parsed without a direction");
	}
	const pane = namedPane(inv);
	if (!pane.ok) {
		logged(`haro-server focus: ${pane.error}`);
		return 2;
	}
	const moved = await askFocus(socketPath(), pane.value, direction);
	if (!moved.ok) {
		logged(`haro-server focus: ${moved.error}`);
		return 1;
	}
	return 0;
}

export async function resume(inv: Invocation): Promise<int32> {
	const command = inv.command;
	if (command === null) { throw new Error("resume parsed without a command"); }
	const pane = namedPane(inv);
	if (!pane.ok) {
		logged(`haro-server resume: ${pane.error}`);
		return 2;
	}
	const recorded = await askResume(socketPath(), pane.value, command);
	if (!recorded.ok) {
		logged(`haro-server resume: ${recorded.error}`);
		return 1;
	}
	return 0;
}

export async function agent(inv: Invocation): Promise<int32> {
	if (inv.hook && inv.pane === null && env.get(PANE_ID_ENV) == "") {
		return 0;
	}
	const pane = namedPane(inv);
	if (!pane.ok) {
		logged(`haro-server agent: ${pane.error}`);
		return 2;
	}
	const scripts = `${resourceRoot()}/assets/agents`;
	const known = agentsIn(scripts);
	const name = inv.agent ?? "";
	if (!known.includes(name)) {
		logged(
			`haro-server agent: ${name} is not an agent Haro resumes: ` +
				`one of ${known.join(", ")}`,
		);
		return 2;
	}
	const told = inv.hook ? readBytes(HOOK_INPUT_BYTES).toString() : "";
	const running = await askForeground(socketPath(), pane.value);
	if (!running.ok) {
		logged(`haro-server agent: ${running.error}`);
		return 1;
	}
	const _pane = env.set(PANE_ID_ENV, `${pane.value as int32}`);
	const _server = env.set(SERVER_BIN_ENV, execPath);
	const ran = runScript(
		[
			`${scripts}/${name}.sh`,
			inv.hook ? HOOK : inv.session,
			inv.agentArgs,
			...running.value,
		],
		told,
	);
	if (!ran.ok) {
		logged(`haro-server agent: ${name}.sh: ${ran.error}`);
		return 1;
	}
	return ran.value;
}
