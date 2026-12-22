import { JsonKind, JsonValue } from "std/core/json";
import {
	PeerInfo,
	TailnetError,
	TailnetFault,
	TailnetPeer,
	TailnetSelf,
	failure,
} from "./identity";
import {
	badOutput,
	field,
	fieldOrNull,
	flag,
	integer,
	text,
	textList,
	textOrEmpty,
} from "./jsonFields";

function tagsOf(v: JsonValue, path: string): Result<Vec<string>, TailnetError> {
	const found = try fieldOrNull(v, path, "Tags");
	if (found === null || found.kind == JsonKind.Null) {
		return Result.ok([]);
	}
	return textList(v, path, "Tags");
}

function firstAddress(ips: Vec<string>, ipv6: boolean): string | null {
	for (const ip of ips) {
		if (ip.includes(":") == ipv6) {
			return ip;
		}
	}
	return null;
}

export function selfFromStatus(
	status: JsonValue,
): Result<TailnetSelf, TailnetError> {
	const state = try text(status, "status", "BackendState");
	if (state != "Running") {
		return Result.err(
			failure(
				TailnetFault.NotRunning,
				`Tailscale is not running (state ${state})`,
			),
		);
	}
	const me = try field(status, "status", "Self");
	const ips = try textList(me, "Self", "TailscaleIPs");
	const ipv4 = firstAddress(ips, false);
	if (ipv4 === null) {
		return Result.err(badOutput("Self.TailscaleIPs holds no IPv4"));
	}
	const userId = try integer(me, "Self", "UserID");
	const users = try field(status, "status", "User");
	const user = try field(users, "User", userId.toString());
	return Result.ok({
		ipv4: ipv4,
		ipv6: firstAddress(ips, true),
		userId: userId,
		loginName: try text(user, `User.${userId}`, "LoginName"),
		hostName: try text(me, "Self", "HostName"),
		tagged: (try tagsOf(me, "Self")).length > 0,
	});
}

export function peersFromStatus(
	status: JsonValue,
	self: TailnetSelf,
): Result<Vec<TailnetPeer>, TailnetError> {
	let out: Vec<TailnetPeer> = [];
	const all = try fieldOrNull(status, "status", "Peer");
	if (all === null || all.kind == JsonKind.Null) {
		return Result.ok(out);
	}
	if (all.kind != JsonKind.Object) {
		return Result.err(badOutput("status.Peer is not an object"));
	}
	for (let i = 0; i < all.keys.length; i++) {
		const path = `Peer[${all.keys[i]}]`;
		const peer = all.values[i];
		const mine = (try integer(peer, path, "UserID")) == self.userId;
		if (!mine || !(try flag(peer, path, "Online"))) {
			continue;
		}
		const ips = try textList(peer, path, "TailscaleIPs");
		const address = firstAddress(ips, false) ?? firstAddress(ips, true);
		if (address === null) {
			return Result.err(badOutput(`${path}.TailscaleIPs is empty`));
		}
		out.push({
			hostName: try text(peer, path, "HostName"),
			address: address,
			os: try textOrEmpty(peer, path, "OS"),
		});
	}
	return Result.ok(out);
}

export function peerFromWhois(
	whois: JsonValue,
): Result<PeerInfo, TailnetError> {
	const node = try field(whois, "whois", "Node");
	const profile = try field(whois, "whois", "UserProfile");
	const nodeUser = try integer(node, "Node", "User");
	const profileId = try integer(profile, "UserProfile", "ID");
	if (nodeUser != profileId) {
		return Result.err(
			badOutput(`Node.User ${nodeUser} is not UserProfile.ID ${profileId}`),
		);
	}
	const hostinfo = try fieldOrNull(node, "Node", "Hostinfo");
	return Result.ok({
		userId: nodeUser,
		loginName: try text(profile, "UserProfile", "LoginName"),
		hostName: try text(node, "Node", "ComputedName"),
		os:
			hostinfo === null ? "" : try textOrEmpty(hostinfo, "Node.Hostinfo", "OS"),
		tags: try tagsOf(node, "Node"),
	});
}
