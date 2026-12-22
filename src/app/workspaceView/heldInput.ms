import { PaneId } from "../../workspace/tree";
import { ServerLink } from "../../client/link";
import { paneOf } from "../panes";
import { LinkedHost, displayName } from "./linkedHost";
import { WorkspaceView } from "./view";

const MAX_HELD_INPUT_BYTES: int64 = 1048576;

// Typing while the server restarts waits here, in order, for the next server.
export function holdInput(
	this v: WorkspaceView,
	h: LinkedHost,
	pane: PaneId,
	bytes: Vec<uint8>,
): void {
	if (h.heldBytes + (bytes.length as int64) > MAX_HELD_INPUT_BYTES) {
		if (h.heldBytes <= MAX_HELD_INPUT_BYTES) {
			v.host.report.note(
				`${h.displayName()}: more than ${MAX_HELD_INPUT_BYTES} bytes ` +
					"typed while the server restarts; the rest is dropped",
			);
		}
		h.heldBytes = MAX_HELD_INPUT_BYTES + 1;
		return;
	}
	h.held.push({ pane, bytes: [...bytes] });
	h.heldBytes += bytes.length as int64;
}

function stopHolding(h: LinkedHost): void {
	h.held = [];
	h.heldBytes = 0;
	h.paused = false;
}

export function resumeInput(h: LinkedHost, link: ServerLink): void {
	const held = h.held;
	stopHolding(h);
	for (const typed of held) {
		if (h.panes.paneOf(typed.pane) !== null) {
			link.input(typed.pane, typed.bytes);
		}
	}
}

export function dropHeldInput(this v: WorkspaceView, h: LinkedHost): void {
	if (h.held.length > 0) {
		v.host.report.note(
			`${h.displayName()}: what was typed while the server restarted ` +
				"is dropped: no server took it",
		);
	}
	stopHolding(h);
}
