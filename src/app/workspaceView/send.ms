import {
	CommandKind,
	WorkspaceCommand,
	WorkspaceError,
	apply,
} from "../../workspace/workspace";
import { notify } from "../components/features/terminal/paneModel";
import { applyEvents } from "./events";
import { LinkedHost, whyUnlinked } from "./linkedHost";
import { WorkspaceView, focusedModel, shownHost } from "./view";

function refused(
	this v: WorkspaceView,
	c: WorkspaceCommand,
	e: WorkspaceError,
): void {
	match (e) {
		WorkspaceError.NoTabAtIndex => {},
		WorkspaceError.NoRoomToSplit => {
			v.focusedModel()?.notify("This pane has no room to split.");
		},
		_ => {
			const kind = c.kind.toString();
			v.host.report.note(`workspace: ${kind} refused: ${e.toString()}`);
		},
	};
}

async function applyCommand(
	this v: WorkspaceView,
	h: LinkedHost,
	c: WorkspaceCommand,
): Promise<void> {
	const applied = h.w.apply(c, v.area.cols, v.area.rows);
	if (!applied.ok) {
		v.refused(c, applied.error);
		return;
	}
	await v.applyEvents(h, applied.value);
}

async function drainQueue(this v: WorkspaceView, h: LinkedHost): Promise<void> {
	h.draining = true;
	while (h.queue.length > 0 && !v.quitting) {
		const next = h.queue.shift();
		if (next !== undefined) { await v.applyCommand(h, next); }
	}
	h.draining = false;
}

export function sendTo(
	this v: WorkspaceView,
	h: LinkedHost,
	c: WorkspaceCommand,
): void {
	if (h.inProcess) {
		h.queue.push(c);
		if (h.draining) { return; }
		const _drained = v.drainQueue(h);
		return;
	}
	const link = h.link;
	if (link === null) {
		v.focusedModel()?.notify(h.whyUnlinked());
		return;
	}
	if (c.kind == CommandKind.Fit) {
		link.fit(v.area.cols, v.area.rows);
	} else {
		link.command(c);
	}
}

export function send(this v: WorkspaceView, c: WorkspaceCommand): void {
	v.sendTo(v.shownHost(), c);
}
