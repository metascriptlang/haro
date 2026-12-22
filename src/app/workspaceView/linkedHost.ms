import { appOf } from "../../vt/programStatus";
import { ContextWatch } from "../../controller/context";
import { PaneId, Placed, panes } from "../../workspace/tree";
import { HostId } from "../../workspace/hosted";
import { PaneContext, copied } from "../../workspace/paneContext";
import {
	Direction,
	Session,
	Tab,
	Workspace,
	WorkspaceCommand,
	layout,
	openSides,
	sessionWith,
} from "../../workspace/workspace";
import { Message } from "../../server/protocol";
import { Dial, ServerLink } from "../../client/link";
import { Layout } from "../../client/wire";
import { paneLabel, programOf, takesPaneKeys } from "../programs";
import { Panes, RunningPane, paneOf } from "../panes";

const LOCAL_LABEL = "local";

export enum LinkState {
	InProcess,
	Connecting,
	Uploading,
	Connected,
	Unkept,
	Offline,
	Refused,
}

export struct HeldInput {
	pane: PaneId;
	bytes: Vec<uint8>;
}

export interface LinkedHost {
	id: HostId;
	label: string;
	dial: Dial | null;
	inProcess: boolean;
	link: ServerLink | null;
	w: Workspace;
	contexts: PaneContext[];
	watches: ContextWatch[];
	panes: Panes;
	state: LinkState;
	reason: string;
	failures: int32;
	retry: number | null;
	dialing: boolean;
	queue: WorkspaceCommand[];
	draining: boolean;
	inbox: Message[];
	receiving: boolean;
	lostWhy: string | null;
	rttMs: float64 | null;
	predicting: boolean;
	paused: boolean;
	held: HeldInput[];
	heldBytes: int64;
}

export function displayName(this h: LinkedHost): string {
	return h.label == "" ? LOCAL_LABEL : h.label;
}

export function stateText(this h: LinkedHost): string {
	return match (h.state) {
		LinkState.InProcess | LinkState.Connected => "",
		LinkState.Connecting => "connecting",
		LinkState.Uploading => "uploading",
		LinkState.Unkept => "no session keeping",
		LinkState.Offline => "offline",
		LinkState.Refused => "refused",
	};
}

export function whyUnlinked(this h: LinkedHost): string {
	const reason = h.reason == "" ? "" : ` (${h.reason})`;
	return `${h.displayName()} is ${h.stateText()}${reason}`;
}

export function latencyText(this h: LinkedHost): string {
	const rttMs = h.rttMs;
	return rttMs === null ? "" : `\u{b7} ${Math.round(rttMs)} ms`;
}

export function isLive(this h: LinkedHost): boolean {
	return match (h.state) {
		LinkState.InProcess | LinkState.Connected | LinkState.Unkept => true,
		_ => false,
	};
}

export function cancelRetry(this h: LinkedHost): void {
	const retry = h.retry;
	if (retry !== null) { clearTimeout(retry); }
	h.retry = null;
}

export function contextOf(
	this h: LinkedHost,
	pane: PaneId,
): PaneContext | null {
	return h.contexts.find((c: PaneContext): boolean => c.pane == pane);
}

export function watchOf(this h: LinkedHost, pane: PaneId): ContextWatch | null {
	return h.watches.find((w: ContextWatch): boolean => w.value.pane == pane);
}

export function takeContext(this h: LinkedHost, context: PaneContext): void {
	h.contexts = h.contexts.filter(
		(c: PaneContext): boolean => c.pane != context.pane,
	);
	h.contexts.push(context.copied());
}

export function forgetContext(this h: LinkedHost, pane: PaneId): void {
	h.contexts = h.contexts.filter((c: PaneContext): boolean => c.pane != pane);
	h.watches = h.watches.filter(
		(w: ContextWatch): boolean => w.value.pane != pane,
	);
}

export function titleOf(this h: LinkedHost, pane: PaneId): string {
	return h.panes.paneOf(pane)?.model.title ?? "";
}

export function paneLabelOf(this h: LinkedHost, pane: PaneId): string {
	const context = h.contextOf(pane);
	const app = context === null ? "" : appOf(context.programs, "");
	const argv = context === null ? [] : context.foreground;
	return paneLabel(programOf(app, argv), h.titleOf(pane));
}

export function runningIds(this h: LinkedHost): PaneId[] {
	return h.panes.running.map((r: RunningPane): PaneId => r.id);
}

export function anyBelled(this h: LinkedHost, ids: PaneId[]): boolean {
	return ids.some(
		(id: PaneId): boolean => h.panes.paneOf(id)?.model.belled ?? false,
	);
}

export function sessionOf(this h: LinkedHost, tab: Tab): Session {
	const session = h.w.sessionWith(tab.session);
	if (session === null) { throw new Error("tab has no session"); }
	return session;
}

export function markSides(this h: LinkedHost): void {
	for (const tab of h.w.tabs) {
		const session = h.sessionOf(tab);
		for (const pane of tab.root.panes()) {
			const context = h.contextOf(pane.id);
			const open =
				context !== null && takesPaneKeys(context.foreground)
					? 0 as BitSet<Direction>
					: h.w.openSides(tab, pane.id, session.cols, session.rows);
			h.panes.paneOf(pane.id)?.model.io.openSides(open);
		}
	}
}

export function placedPanes(this h: LinkedHost, tab: Tab): Placed[] {
	const session = h.sessionOf(tab);
	return tab.layout(session.cols, session.rows, h.w.dividerCells);
}

export function adopt(this h: LinkedHost, layout: Layout): void {
	h.contexts = layout.contexts.map((c: PaneContext): PaneContext => c.copied());
	h.w.sessions = layout.sessions;
	h.w.tabs = layout.tabs;
	h.w.active = layout.active;
}
