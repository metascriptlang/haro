import {
	PeerInfo,
	TailnetAllow,
	TailnetError,
	TailnetSelf,
} from "./identity";
import { peerAllowed } from "./tailscale";

export struct TailnetListen {
	address: string;
	port: int32;
	admits: string;
	admit: (remote: string) => Promise<Result<PeerInfo, TailnetError>>;
}

export struct TailnetChoice {
	port: int32;
	allow: TailnetAllow;
}

export function listenAddress(self: TailnetSelf): string {
	return self.ipv4;
}

export function tailnetListen(
	self: TailnetSelf,
	port: int32,
	allow: TailnetAllow,
): TailnetListen {
	return {
		address: listenAddress(self),
		port: port,
		admits: allow == TailnetAllow.Owner
			? `its owner ${self.loginName}`
			: "any identified tailnet user",
		admit: (remote: string): Promise<Result<PeerInfo, TailnetError>> =>
			peerAllowed(remote, self, allow),
	};
}
