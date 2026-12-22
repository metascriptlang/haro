
export enum TailnetFault {
	CliMissing,
	NotRunning,
	CliFailed,
	Timeout,
	BadOutput,
	NotTailnetAddress,
	UnknownPeer,
	OtherUser,
	NoOwner,
}

export enum TailnetAllow {
	Owner,
	Identified,
}

export struct TailnetError {
	fault: TailnetFault;
	detail: string;
}

export struct TailnetSelf {
	ipv4: string;
	ipv6: string | null;
	userId: int64;
	loginName: string;
	hostName: string;
	tagged: boolean;
}

export struct PeerInfo {
	userId: int64;
	loginName: string;
	hostName: string;
	os: string;
	tags: Vec<string>;
}

export struct TailnetPeer {
	hostName: string;
	address: string;
	os: string;
}

export function failure(fault: TailnetFault, detail: string): TailnetError {
	return { fault: fault, detail: detail };
}

export function identityOf(peer: PeerInfo): string {
	const who = peer.tags.length > 0 ? peer.tags.join(",") : peer.loginName;
	return `${who} on ${peer.hostName}`;
}

export function admit(
	peer: PeerInfo,
	self: TailnetSelf,
	allow: TailnetAllow,
): Result<PeerInfo, TailnetError> {
	if (allow == TailnetAllow.Identified) {
		return Result.ok(peer);
	}
	if (self.tagged) {
		return Result.err(
			failure(
				TailnetFault.NoOwner,
				`${self.hostName} is a tagged machine with no owner, so only --tailnet-allow-identified lets anyone in`,
			),
		);
	}
	if (peer.tags.length > 0) {
		return Result.err(
			failure(
				TailnetFault.NoOwner,
				`${peer.hostName} is a tagged device (${peer.tags.join(",")}) with no owner, not ${self.loginName}`,
			),
		);
	}
	if (peer.userId != self.userId) {
		return Result.err(
			failure(
				TailnetFault.OtherUser,
				`${peer.hostName} belongs to ${peer.loginName}, not ${self.loginName}`,
			),
		);
	}
	return Result.ok(peer);
}
