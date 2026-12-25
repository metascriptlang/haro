import { Drained, label } from "../../controller/io";
import { TermError } from "../../controller/term";
import { wait } from "../../pty/pty";
import { PaneId } from "../../workspace/tree";
import { input } from "../holderLink";
import { contextChanged } from "./metadata";
import { HostedPane, PaneHost, paneOf } from "./state";

export function deliver(
	this h: PaneHost,
	id: PaneId,
	drained: Drained,
): TermError | null {
	let refused: TermError | null = null;
	for (const f of drained.failures) {
		if (!f.started && refused === null) { refused = f.error; }
		h.sink.failed(id, `${f.where.label()}: ${f.error}`);
	}
	for (let i = 0; i < drained.output.length; i++) {
		h.sink.output(
			id,
			drained.output[i].seq,
			drained.output[i].bytes,
			drained.output[i].readAt,
		);
	}
	const exit = drained.exit;
	if (exit !== null) { h.sink.exit(id, exit.code); }
	return refused;
}

async function replied(this h: PaneHost, pane: HostedPane): Promise<void> {
	const link = pane.link;
	if (link === null) { return; }
	const replies = await pane.shell.replies();
	if (replies.length > 0) {
		const _sent = link.input(pane.id as uint32, replies);
	}
}

export function drain(this h: PaneHost, pane: HostedPane): void {
	if (pane.draining) {
		pane.again = true;
		return;
	}
	pane.again = false;
	pane.held = !h.sink.room(pane.id);
	if (pane.held) { return; }
	pane.draining = true;
	pane.shell
		.output()
		.then((drained: Drained | null): void => {
			pane.draining = false;
			if (h.paneOf(pane.id) !== pane) { return; }
			if (drained !== null) {
				const _refused = h.deliver(pane.id, drained);
				if (drained.more) { pane.again = true; }
			}
			const _replied = h.replied(pane);
			const _metadata = h.contextChanged(pane);
			if (pane.again) { h.drain(pane); }
		})
		.catch((e: Error): void => {
			pane.draining = false;
			if (h.paneOf(pane.id) !== pane) { return; }
			h.sink.failed(pane.id, `output: ${e}`);
		});
}

function ready(this pane: HostedPane): boolean {
	const native = pane.native;
	if (native === null) { return true; }
	const ready = native.wait(0);
	return !ready.ok || ready.value;
}

export function wake(this h: PaneHost): void {
	for (const pane of h.panes) {
		if (pane.ready()) { h.drain(pane); }
	}
}

export function holding(this h: PaneHost): boolean {
	return h.panes.some((pane: HostedPane): boolean => pane.held);
}

export function release(this h: PaneHost): void {
	for (const pane of h.panes) {
		if (pane.held) { h.drain(pane); }
	}
}
