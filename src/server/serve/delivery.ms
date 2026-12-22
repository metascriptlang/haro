import { append } from "../../pty/bytes";
import { Pane, PaneId, panes } from "../../workspace/tree";
import { readsUnseen, snapshot } from "../paneHost";
import {
	Message,
	MessageKind,
	ScreenFormat,
	encode,
	encodeOutput,
	packed,
	screenFormat,
} from "../protocol";
import { handed, jumped } from "../trace";
import { Client, Sight, live, skipping, viewFor, viewOf } from "./client";
import { Server, enqueue, hostOf, log, paneIds } from "./server";

const PACED_RTT_MS: float64 = 20;
const ECHO_MS: float64 = 50;
const PACED_BYTES: int32 = 64 * 1024;

struct OutputFrame {
	pane: PaneId;
	seq: int64;
	bytes: uint8[];
	readAt: float64;
	carried: int32;
}

export function sendTo(this s: Server, c: Client, m: Message): void {
	const bytes = encode(m, c.version);
	if (!bytes.ok) {
		s.log(`${m.kind.toString()} not sent: ${bytes.error.toString()}`);
		return;
	}
	s.flushPaced(c);
	const _sent = c.conn.send(s.packedFor(c, bytes.value));
}

function packedFor(this s: Server, c: Client, frame: uint8[]): uint8[] {
	return c.remote && s.packing ? packed(frame) : frame;
}

export function broadcast(this s: Server, m: Message): void {
	for (const c of s.clients) {
		if (c.attached) { s.sendTo(c, m); }
	}
}

export function output(
	this s: Server,
	pane: PaneId,
	seq: int64,
	bytes: Readonly<Span<uint8>>,
	readAt: float64,
): void {
	const frame = encodeOutput(pane, seq as uint64, bytes);
	if (!frame.ok) {
		s.log(`Output not sent: ${frame.error.toString()}`);
		return;
	}
	const ready: OutputFrame = {
		pane: pane,
		seq: seq,
		bytes: frame.value,
		readAt: readAt,
		carried: bytes.length,
	};
	let remote = false;
	for (const c of s.clients) {
		if (c.remote && c.live(pane) && s.paces(c, pane, performance.now())) {
			s.pace(c, pane, seq, bytes, readAt);
		} else {
			if (c.remote) { s.flushPaced(c, pane); }
			s.route(c, ready);
		}
		remote = remote || c.remote && c.attached;
	}
	if (remote && s.unseenChanged(pane)) { s.tellUnseen(pane); }
}

export function unseenChanged(this s: Server, pane: PaneId): boolean {
	const now = s.hostOf().readsUnseen(pane);
	if (now == s.unseen.includes(pane)) {
		return false;
	}
	s.unseen = now
		? [...s.unseen, pane]
		: s.unseen.filter((p: PaneId): boolean => !(p == pane));
	return true;
}

export function tellUnseen(this s: Server, pane: PaneId): void {
	const told: Message = {
		kind: MessageKind.Unseen,
		pane: pane,
		unseen: s.unseen.includes(pane),
	};
	for (const c of s.clients) {
		if (c.remote && c.attached) { s.sendTo(c, told); }
	}
}

function route(this s: Server, c: Client, out: OutputFrame): void {
	const view = c.viewOf(out.pane);
	if (view === null) {
		if (c.attached) { s.forward(c, out); }
	} else if (view.sight == Sight.Shooting) {
		view.held.push({ seq: out.seq, frame: out.bytes });
	} else if (view.sight == Sight.Live && out.seq > view.after) {
		s.forward(c, out);
	}
}

function paces(this s: Server, c: Client, pane: PaneId, now: float64): boolean {
	if (c.rttMs < PACED_RTT_MS) { return false; }
	for (const t of s.typed) {
		if (t.pane == pane) { return now - t.at > ECHO_MS; }
	}
	return true;
}

function pace(
	this s: Server,
	c: Client,
	pane: PaneId,
	seq: int64,
	bytes: Readonly<Span<uint8>>,
	readAt: float64,
): void {
	let at = -1;
	for (let i = 0; i < c.paced.length; i++) {
		if (c.paced[i].pane == pane) { at = i; }
	}
	if (at < 0) {
		c.paced.push({ pane: pane, seq: seq, bytes: [], readAt: readAt });
		at = c.paced.length - 1;
	}
	c.paced[at].seq = seq;
	c.paced[at].bytes.append(bytes);
	if (c.paced[at].bytes.length >= PACED_BYTES) {
		s.flushPaced(c, pane);
		return;
	}
	if (c.pacing === null) {
		c.pacing = setTimeout((): void => {
			c.pacing = null;
			s.flushPaced(c);
		}, Math.max(1, Math.round(Math.min(s.paceCapMs, c.rttMs / 2))) as int32);
	}
}

function flushPaced(
	this s: Server,
	c: Client,
	only: PaneId | null = null,
): void {
	if (c.paced.length == 0) {
		return;
	}
	const all = c.paced;
	c.paced = [];
	for (const p of all) {
		if (only !== null && !(p.pane == only)) {
			c.paced.push(p);
			continue;
		}
		const frame = encodeOutput(p.pane, p.seq as uint64, p.bytes);
		if (!frame.ok) {
			s.log(`Output not sent: ${frame.error.toString()}`);
			continue;
		}
		s.route(c, {
			pane: p.pane,
			seq: p.seq,
			bytes: frame.value,
			readAt: p.readAt,
			carried: p.bytes.length,
		});
	}
	if (c.paced.length == 0 && c.pacing !== null) {
		clearTimeout(c.pacing);
		c.pacing = null;
	}
}

function forward(this s: Server, c: Client, out: OutputFrame): void {
	if (c.conn.queued() + (out.bytes.length as int64) > s.jumpBytes) {
		s.jump(c, out.pane);
		return;
	}
	const _sent = c.conn.send(s.packedFor(c, out.bytes), out.pane as int32);
	s.trace?.handed(c.conn, out.pane, out.seq, out.readAt, out.carried);
}

function jump(this s: Server, c: Client, pane: PaneId): void {
	s.trace?.jumped(pane, c.conn.queued());
	const _dropped = c.conn.drop(pane as int32);
	c.viewFor(pane).sight = Sight.Skipped;
	for (const other of s.paneIds()) {
		if (other != pane && c.conn.drop(other as int32) > 0) {
			c.viewFor(other).sight = Sight.Skipped;
		}
	}
	s.resyncWhenIdle(c);
}

function resyncWhenIdle(this s: Server, c: Client): void {
	if (c.resyncQueued) { return; }
	c.resyncQueued = true;
	c.conn.whenIdle((): void => {
		s.enqueue(async (): Promise<void> => { await s.resync(c); });
	});
}

async function resync(this s: Server, c: Client): Promise<void> {
	const wanted = screenFormat(c.vtBuild, s.vtBuild);
	for (const tab of s.workspace.tabs) {
		for (const pane of tab.root.panes()) {
			if (!c.conn.isOpen()) { return; }
			const view = c.viewOf(pane.id);
			if (view !== null && view.sight == Sight.Skipped) {
				await s.screenTo(c, pane, wanted);
			}
		}
	}
	c.resyncQueued = false;
	if (c.skipping()) { s.resyncWhenIdle(c); }
}

export async function screenTo(
	this s: Server,
	c: Client,
	pane: Pane,
	wanted: ScreenFormat,
): Promise<void> {
	const cols = pane.rect.cols;
	const rows = pane.rect.rows;
	const view = c.viewFor(pane.id);
	s.flushPaced(c, pane.id);
	view.sight = Sight.Shooting;
	view.held = [];
	const shot = await s.hostOf().snapshot(pane.id, wanted, s.setup.screenLimit);
	if (view.sight != Sight.Shooting || !c.conn.isOpen()) { return; }
	view.sight = Sight.Live;
	view.after = shot.ok ? shot.value.seq : 0;
	if (!shot.ok) {
		const why = shot.error.toString();
		s.log(`pane ${pane.id as int32} screen sent empty: ${why}`);
	}
	s.sendTo(c, {
		kind: MessageKind.Screen,
		pane: pane.id,
		cols: cols,
		rows: rows,
		format: shot.ok ? shot.value.format : ScreenFormat.VtBytes,
		bytes: shot.ok ? [...shot.value.bytes] : [],
	});
	const held = view.held;
	view.held = [];
	for (const h of held) {
		if (h.seq > view.after && view.sight == Sight.Live) {
			s.forward(c, {
				pane: pane.id,
				seq: h.seq,
				bytes: h.frame,
				readAt: -1,
				carried: h.frame.length,
			});
		}
	}
}

export function screenReplaced(this s: Server, pane: PaneId): void {
	for (const c of s.clients) {
		if (!c.attached) { continue; }
		c.viewFor(pane).sight = Sight.Skipped;
		s.resyncWhenIdle(c);
	}
}
