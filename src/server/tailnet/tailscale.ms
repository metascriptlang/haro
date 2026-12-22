import { JsonValue } from "std/core/json";
import { tailnetHost } from "./address";
import { peerFromWhois, peersFromStatus, selfFromStatus } from "./answers";
import { installedClis, runCli, runCliPolled } from "./command";
import {
	PeerInfo,
	TailnetAllow,
	TailnetError,
	TailnetFault,
	TailnetPeer,
	TailnetSelf,
	admit,
	failure,
} from "./identity";
import { parsed } from "./jsonFields";

const CLI_TIMEOUT_MS: int32 = 5000;

export function statusVia(programs: string[]): Result<JsonValue, TailnetError> {
	const answer = runCli(programs, ["status", "--json"], CLI_TIMEOUT_MS);
	if (!answer.ok) {
		const e = answer.error;
		return Result.err(
			e.fault == TailnetFault.CliFailed
				? failure(TailnetFault.NotRunning, e.detail)
				: e,
		);
	}
	return parsed(answer.value, "tailscale status --json");
}

export function tailnetSelf(): Result<TailnetSelf, TailnetError> {
	return selfFromStatus(try statusVia(installedClis()));
}

export function peers(): Result<Vec<TailnetPeer>, TailnetError> {
	const status = try statusVia(installedClis());
	return peersFromStatus(status, try selfFromStatus(status));
}

export async function admittedVia(
	programs: Readonly<string[]>,
	remote: string,
	self: TailnetSelf,
	allow: TailnetAllow,
): Promise<Result<PeerInfo, TailnetError>> {
	try tailnetHost(remote);
	const answer = await runCliPolled(
		programs,
		["whois", "--json", remote],
		CLI_TIMEOUT_MS,
	);
	if (!answer.ok) {
		const e = answer.error;
		return Result.err(
			e.fault == TailnetFault.CliFailed
				? failure(TailnetFault.UnknownPeer, `${remote}: ${e.detail}`)
				: e,
		);
	}
	return admit(
		try peerFromWhois(try parsed(answer.value, "tailscale whois --json")),
		self,
		allow,
	);
}

export async function peerAllowed(
	remote: string,
	self: TailnetSelf,
	allow: TailnetAllow,
): Promise<Result<PeerInfo, TailnetError>> {
	return await admittedVia(installedClis(), remote, self, allow);
}
