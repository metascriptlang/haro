import { readBytes } from "std/io";
import { env } from "std/process";
import { PANE_ID_ENV } from "../../controller/ptySpec";
import { PaneId } from "../../workspace/tree";
import { HookAction, hookRecord, recordRefusal } from "../agents";
import { Invocation, paneIdOf } from "../cli";
import { askAgent, askFocus } from "../control";
import { socketPath } from "../transport";
import { logged } from "./stateLog";

const HOOK_INPUT_BYTES: int32 = 1048576;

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

export async function agent(inv: Invocation): Promise<int32> {
	if (inv.hook && inv.pane === null && env.get(PANE_ID_ENV) == "") {
		return 0;
	}
	const pane = namedPane(inv);
	if (!pane.ok) {
		logged(`haro-server agent: ${pane.error}`);
		return 2;
	}
	let name = inv.agent ?? "";
	let session = inv.session;
	if (inv.hook && name != "") {
		const heard = hookRecord(readBytes(HOOK_INPUT_BYTES).toString());
		if (heard.action == HookAction.Skip) { return 0; }
		session = heard.session;
		if (heard.action == HookAction.Clear) { name = ""; }
	}
	if (name != "") {
		const refusal = recordRefusal(name, session, inv.agentArgs);
		if (refusal != "") {
			logged(`haro-server agent: ${refusal}`);
			return 2;
		}
	}
	const recorded = await askAgent(
		socketPath(),
		pane.value,
		name,
		session,
		inv.agentArgs,
	);
	if (!recorded.ok) {
		logged(`haro-server agent: ${recorded.error}`);
		return 1;
	}
	return 0;
}
