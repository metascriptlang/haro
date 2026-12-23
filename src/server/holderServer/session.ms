import { HeldPty } from "../../pty/heldPty";
import {
	HOLDER_VERSION,
	HeldPane,
	HolderFrame,
	KIND_HELLO,
	PreviousMode,
	encodeTail,
	encodeWelcome,
	parseHelloPayload,
	push,
} from "../holderProtocol";
import { loginSession } from "../loginSession";
import { CloseReason, Connection } from "../transport";
import { command } from "./commands";
import { pumpAll } from "./pump";
import { Holder, Link, coreGone, log, refuse, toCore } from "./state";
import { heldExit } from "./terminal";

export function accepted(this h: Holder, conn: Connection): void {
	if (h.stopping) {
		conn.close();
		return;
	}
	const link = new Link(conn);
	h.links.push(link);
	conn.start(
		(chunk: uint8[]): void => { h.received(link, chunk); },
		(why: CloseReason): void => { h.closed(link, why); },
	);
}

function closed(this h: Holder, link: Link, why: CloseReason): void {
	h.links = h.links.filter((l: Link): boolean => l !== link);
	if (h.core !== link) { return; }
	h.log(`core ${link.generation} gone: ${why.toString()}`);
	h.coreGone(PreviousMode.Crash);
}

function received(this h: Holder, link: Link, chunk: uint8[]): void {
	if (link.done || h.stopping) { return; }
	const frames = link.decoder.push(chunk);
	if (!frames.ok) {
		h.log(`core ${link.generation}: ${frames.error.toString()}`);
		link.done = true;
		link.conn.close();
		return;
	}
	for (const frame of frames.value) {
		if (link.done || h.stopping || !link.conn.isOpen()) { return; }
		if (link.generation == 0) {
			h.hello(link, frame);
		} else if (h.core === link) {
			h.command(link, frame);
		} else {
			return;
		}
	}
}

function hello(this h: Holder, link: Link, frame: HolderFrame): void {
	if (frame.kind != KIND_HELLO) {
		h.refuse(link, `a connection began with frame ${frame.kind}, not a hello`);
		return;
	}
	const parsed = parseHelloPayload(frame.payload);
	if (!parsed.ok) {
		h.refuse(link, `hello: ${parsed.error}`);
		return;
	}
	if (h.core !== null) { h.coreGone(PreviousMode.Crash); }
	h.generation += 1;
	link.generation = h.generation;
	const ordered = [...h.panes];
	ordered.sort(
		(a: HeldPty, b: HeldPty): number => (a.id as number) - (b.id as number),
	);
	const inventory: HeldPane[] = ordered.map(
		(pane: HeldPty): HeldPane => ({
			id: pane.id,
			pid: pane.pid(),
			cols: pane.cols(),
			rows: pane.rows(),
			exit: heldExit(pane),
		}),
	);
	h.core = link;
	h.toCore(
		encodeWelcome({
			version: HOLDER_VERSION,
			instance: h.instance,
			pid: h.pid,
			build: h.setup.build,
			draining: h.draining,
			previous: h.previous,
			panes: inventory,
			login: loginSession(),
		}),
	);
	for (const pane of ordered) {
		h.toCore(encodeTail(pane.id, pane.tail()));
		pane.adopted();
	}
	h.keeping = false;
	link.conn.watchSent((total: int64): void => { h.pumpAll(); });
	h.pumpAll();
}
