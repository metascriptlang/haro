import { TailnetListen, identityOf } from "../tailnet";
import { CloseReason, Connection, listenTcp, peerAddress } from "../transport";
import { Client } from "./client";
import { releaseHeld, sentOn } from "./flow";
import { data } from "./requests";
import { Server, log } from "./server";

export const LOCAL: string = "local";
const MAX_ADMITTING: int32 = 8;

export function welcome(
	this s: Server,
	conn: Connection,
	identity: string,
): void {
	if (s.stopping) {
		conn.close();
		return;
	}
	const c = new Client(conn, identity);
	c.remote = identity != LOCAL;
	s.clients.push(c);
	conn.watchSent((total: int64): void => { s.sentOn(c, total); });
	conn.start(
		(chunk: uint8[]): void => { s.data(c, chunk); },
		(why: CloseReason): void => { s.left(c, why); },
	);
}

function left(this s: Server, c: Client, why: CloseReason): void {
	c.paced = [];
	const pacing = c.pacing;
	if (pacing !== null) { clearTimeout(pacing); }
	c.pacing = null;
	s.clients = s.clients.filter((other: Client): boolean => other !== c);
	if (why == CloseReason.Backlogged) {
		s.log("a client fell too far behind and was cut");
	}
	s.releaseHeld();
}

function admit(this s: Server, conn: Connection, tailnet: TailnetListen): void {
	const remote = peerAddress(conn.fd);
	if (remote === null) {
		s.log("tailnet peer refused: its address is unknown");
		conn.close();
		return;
	}
	if (s.admitting.length >= MAX_ADMITTING) {
		s.log(
			`tailnet peer ${remote} refused: ${MAX_ADMITTING} other peers ` +
				"are still being identified",
		);
		conn.close();
		return;
	}
	s.admitting.push(conn);
	const _checking = s.identify(conn, remote, tailnet);
}

async function identify(
	this s: Server,
	conn: Connection,
	remote: string,
	tailnet: TailnetListen,
): Promise<void> {
	const allowed = await tailnet.admit(remote);
	s.admitting = s.admitting.filter(
		(other: Connection): boolean => other !== conn,
	);
	if (s.stopping || !conn.isOpen()) {
		conn.close();
		return;
	}
	if (!allowed.ok) {
		s.log(`tailnet peer ${remote} refused: ${allowed.error.detail}`);
		conn.close();
		return;
	}
	const identity = identityOf(allowed.value);
	s.log(`tailnet peer ${remote} (${identity}) admitted`);
	s.welcome(conn, identity);
}

export function listenTailnet(this s: Server, tailnet: TailnetListen): void {
	const address = tailnet.address;
	const listening = listenTcp(address, tailnet.port, {
		accepted: (c: Connection): void => { s.admit(c, tailnet); },
		failed: (): void => { s.log("the tailnet listener stopped accepting"); },
	});
	if (!listening.ok) {
		s.log(
			`tailnet ${address}:${tailnet.port} not served: ` +
				listening.error.toString(),
		);
		return;
	}
	s.listeners.push(listening.value);
	const serving = `tailnet ${address}:${tailnet.port} for ${tailnet.admits}`;
	s.serving.push(serving);
	s.log(`serving the ${serving}`);
}
