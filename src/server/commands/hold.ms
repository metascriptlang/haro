import { HARO_BUILD } from "../buildVersion";
import { Invocation } from "../cli";
import { GRACE_MS, Holder, start as startHolder } from "../holderServer";
import { leaveSession } from "./session";
import { start } from "./start";
import { logged } from "./stateLog";

when (macos) {
	import { argv } from "std/process";
	import { holderCheckIn, holderDisclaim } from "../launchd/holder";
}

export async function hold(inv: Invocation): Promise<int32> {
	const socket = inv.socket;
	if (socket === null) { throw new Error("hold parsed without a socket"); }
	when (macos) {
		const refused = holderDisclaim(argv.slice(1));
		if (refused !== null) {
			logged(`haro holder: ${refused}`);
			return 1;
		}
		const registered = await holderCheckIn();
		if (!registered.ok) {
			logged(
				"haro holder: background app registration unavailable: " +
					registered.error,
			);
		}
	}
	leaveSession();
	const held = Holder.startHolder({
		socket: socket,
		build: HARO_BUILD,
		graceMs: GRACE_MS,
		launchCore: (): void => { const _starting = start(inv, logged); },
		log: logged,
	});
	if (!held.ok) {
		logged(`haro-server hold: ${held.error}`);
		return 1;
	}
	return await held.value.finished;
}
