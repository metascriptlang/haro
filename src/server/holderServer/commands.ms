import { NativePty, foregroundGroup, open } from "../../pty/pty";
import { HeldPty, childPid } from "../../pty/heldPty";
import {
	GoodbyeMode,
	HolderFrame,
	KIND_DRAIN,
	KIND_FOREGROUND,
	KIND_GOODBYE,
	KIND_INPUT,
	KIND_RELEASE,
	KIND_RESIZE,
	KIND_SIGNAL,
	KIND_SPAWN,
	PreviousMode,
	SpawnPayload,
	encodeBye,
	encodeForegroundIs,
	encodeSpawnFailed,
	encodeSpawned,
	parseGoodbyePayload,
	parseResizePayload,
	parseSignalPayload,
	parseSpawnPayload,
} from "../holderProtocol";
import { Connection } from "../transport";
import {
	Holder,
	Link,
	coreGone,
	exitIfDrained,
	log,
	paneOf,
	refuse,
	stop,
	toCore,
} from "./state";
import { KILL_SIGNAL, signalTerminal } from "./terminal";

const SHUTDOWN_FLUSH_MS: int32 = 5000;
const FLUSH_POLL_MS: int32 = 5;

function spawn(this h: Holder, id: uint32, spec: SpawnPayload): void {
	const held = h.paneOf(id);
	if (held !== null) {
		h.toCore(encodeSpawned(id, { pid: held.pid() }));
		return;
	}
	if (h.draining) {
		h.toCore(
			encodeSpawnFailed(id, {
				error: "holder is draining; start a terminal through the current core",
			}),
		);
		return;
	}
	const opened = NativePty.open(
		spec.commandLine,
		spec.cols,
		spec.rows,
		spec.cwd,
		spec.cellWidth,
		spec.cellHeight,
		spec.shellScripts,
		spec.env,
	);
	if (!opened.ok) {
		const why = opened.error.toString();
		const error = `cannot start ${spec.commandLine}: ${why}`;
		h.log(`${id}: ${error}`);
		h.toCore(encodeSpawnFailed(id, { error: error }));
		return;
	}
	const native = opened.value;
	const pane = new HeldPty(native, id, native.childPid(), spec.cols, spec.rows);
	h.panes.push(pane);
	h.toCore(encodeSpawned(id, { pid: pane.pid() }));
}

function input(this h: Holder, id: uint32, bytes: uint8[]): void {
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	const wrote = pane.write(bytes);
	if (!wrote.ok && pane.exit() === null) {
		h.log(`input to ${id}: ${wrote.error.toString()}`);
	}
}

function resize(
	this h: Holder,
	link: Link,
	id: uint32,
	payload: uint8[],
): void {
	const size = parseResizePayload(payload);
	if (!size.ok) {
		h.refuse(link, `resize ${id}: ${size.error}`);
		return;
	}
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	const s = size.value;
	const resized = pane.resize(s.cols, s.rows, s.cellWidth, s.cellHeight);
	if (!resized.ok) { h.log(`resize ${id}: ${resized.error.toString()}`); }
}

function signal(
	this h: Holder,
	link: Link,
	id: uint32,
	payload: uint8[],
): void {
	const sig = parseSignalPayload(payload);
	if (!sig.ok) {
		h.refuse(link, `signal ${id}: ${sig.error}`);
		return;
	}
	const pane = h.paneOf(id);
	if (pane !== null) { signalTerminal(pane, sig.value.signal); }
}

function answerForeground(this h: Holder, id: uint32): void {
	const pane = h.paneOf(id);
	const live = pane !== null && pane.exit() === null;
	h.toCore(
		encodeForegroundIs(id, {
			pgid: live ? pane.native.foregroundGroup() : -1,
			busy: live && pane.busy(),
			foreground: live ? pane.foreground() : "",
			unseen: live && pane.unseen(),
		}),
	);
}

function release(this h: Holder, id: uint32): void {
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	h.panes = h.panes.filter((p: HeldPty): boolean => p.id != id);
	pane.close();
	h.exitIfDrained();
}

// Handover: the core saved its screens up to here, so the next one replays only
// what follows, and none of it is dropped. Shutdown: the holder ends its
// programs and exits.
function goodbye(this h: Holder, link: Link, mode: GoodbyeMode): void {
	if (mode == GoodbyeMode.Shutdown) {
		h.stopping = true;
		for (const pane of h.panes) { signalTerminal(pane, KILL_SIGNAL); }
		h.toCore(encodeBye());
		h.core = null;
		link.done = true;
		link.conn.finish();
		const _exiting = h.stopAfterFlush(link.conn);
		return;
	}
	for (const pane of h.panes) { pane.cutoff(); }
	h.keeping = true;
	h.toCore(encodeBye());
	h.coreGone(PreviousMode.Handover);
}

async function stopAfterFlush(this h: Holder, conn: Connection): Promise<void> {
	const deadline = Date.now() + SHUTDOWN_FLUSH_MS;
	while (conn.isOpen() && Date.now() < deadline) {
		await sleepAsync(FLUSH_POLL_MS);
	}
	h.stop();
}

export function command(this h: Holder, link: Link, frame: HolderFrame): void {
	const id = frame.pane;
	match (frame.kind) {
		KIND_SPAWN => {
			const spec = parseSpawnPayload(frame.payload);
			if (spec.ok) {
				h.spawn(id, spec.value);
			} else {
				h.refuse(link, `spawn ${id}: ${spec.error}`);
			}
		},
		KIND_INPUT => { h.input(id, frame.payload); },
		KIND_RESIZE => { h.resize(link, id, frame.payload); },
		KIND_SIGNAL => { h.signal(link, id, frame.payload); },
		KIND_FOREGROUND => { h.answerForeground(id); },
		KIND_RELEASE => { h.release(id); },
		KIND_DRAIN => {
			h.draining = true;
			h.exitIfDrained();
		},
		KIND_GOODBYE => {
			const mode = parseGoodbyePayload(frame.payload);
			if (mode.ok) {
				h.goodbye(link, mode.value.mode);
			} else {
				h.refuse(link, `goodbye: ${mode.error}`);
			}
		},
		_ => {},
	};
}
