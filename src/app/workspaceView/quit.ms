import { closed } from "../../controller/shell";
import { LinkedHost, cancelRetry } from "./linkedHost";
import { WorkspaceView } from "./view";

export async function closeHostShells(h: LinkedHost): Promise<void> {
	const running = [...h.panes.running];
	for (const r of running) { await closed(r.shell); }
}

export async function closeShells(this v: WorkspaceView): Promise<void> {
	for (const h of v.hosts) { await closeHostShells(h); }
}

export async function quit(this v: WorkspaceView): Promise<void> {
	if (v.quitting) { return; }
	v.quitting = true;
	for (const h of v.hosts) {
		h.cancelRetry();
		h.link?.detach();
	}
	await v.closeShells();
	v.host.quit();
}
