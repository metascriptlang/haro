import { syncCheckout } from "../../controller/checkout";
import { looked as lookedAt, refresh } from "../../controller/context";
import { PaneContext, bounded, copied } from "../../workspace/paneContext";
import { PaneId } from "../../workspace/tree";
import { askForeground } from "../holderLink";
import { HostedPane, PaneHost, paneOf, standsIn } from "./state";

async function heldForeground(
	this h: PaneHost,
	pane: HostedPane,
): Promise<void> {
	const link = pane.link;
	if (link === null) { return; }
	const got = await link.askForeground(pane.id as uint32);
	if (got === null) { return; }
	pane.shell.heldForeground(got.busy, got.pgid);
}

export async function contextChanged(
	this h: PaneHost,
	pane: HostedPane,
): Promise<void> {
	try {
		await h.heldForeground(pane);
		const changed = await refresh(pane.shell, pane.context);
		if (changed && h.paneOf(pane.id) === pane) { h.sink.changed(); }
	} catch (error) {
		if (h.paneOf(pane.id) !== pane) { return; }
		h.sink.failed(pane.id, `metadata: ${error}`);
	}
}

export async function sync(this h: PaneHost, id: PaneId): Promise<string> {
	const pane = h.paneOf(id);
	if (pane === null) { return `pane ${id as int32} does not exist`; }
	const checkout = pane.context.checkout;
	if (checkout.upstream == "") {
		return `pane ${id as int32} is not on a branch that tracks an upstream`;
	}
	const sharing = (): HostedPane[] =>
		h.panes.filter(
			(p: HostedPane): boolean => p.context.checkout.root == checkout.root,
		);
	if (sharing().some((p: HostedPane): boolean => p.context.syncing)) {
		return "";
	}
	for (const p of sharing()) {
		p.context.syncing = true;
		p.context.value.syncing = true;
	}
	h.sink.changed();
	const failed = await syncCheckout(checkout.root, checkout.branch);
	for (const p of sharing()) {
		p.context.syncing = false;
		p.context.syncError =
			failed == "" ? "" : `sync ${checkout.branch}: ${failed}`;
		p.context.loaded = false;
		await h.contextChanged(p);
	}
	return failed;
}

export function looked(this h: PaneHost, id: PaneId, turns: uint64): boolean {
	const pane = h.paneOf(id);
	return pane !== null && pane.context.lookedAt(turns);
}

export function contexts(this h: PaneHost): PaneContext[] {
	return h.panes.map((p: HostedPane): PaneContext => p.context.value.copied());
}

export async function foreground(
	this h: PaneHost,
	id: PaneId,
): Promise<string[]> {
	const pane = h.paneOf(id);
	if (pane === null) { return []; }
	await h.heldForeground(pane);
	return bounded(await pane.shell.foreground());
}

export async function busy(this h: PaneHost, id: PaneId): Promise<boolean> {
	const pane = h.paneOf(id);
	if (pane === null) { return false; }
	if (pane.standsIn()) { return true; }
	await h.heldForeground(pane);
	return await pane.shell.busy();
}
