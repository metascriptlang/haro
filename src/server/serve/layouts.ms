import { PaneId } from "../../workspace/tree";
import { selectedTab } from "../../workspace/session/selection";
import { EventKind, WorkspaceEvent } from "../../workspace/workspace";
import { MessageKind } from "../protocol";
import { Client } from "./client";
import { sendTo } from "./delivery";
import { keepSoon } from "./keep";
import { Server, liveContexts, paneIds } from "./server";

export function sendLayout(this s: Server, c: Client): void {
	const live = s.paneIds();
	s.sendTo(c, {
		kind: MessageKind.Layout,
		sessions: s.workspace.sessions,
		contexts: s.liveContexts(live),
		tabs: s.workspace.tabs,
		active: c.selection.selectedTab(s.workspace)?.id ?? null,
	});
}

export function broadcastLayouts(this s: Server): void {
	for (const c of s.clients) {
		if (c.attached) { s.sendLayout(c); }
	}
	s.keepSoon();
}

export function broadcastEvent(this s: Server, event: WorkspaceEvent): void {
	for (const c of s.clients) {
		if (!c.attached) { continue; }
		if (event.kind == EventKind.FocusChanged) {
			const tab = c.selection.selectedTab(s.workspace);
			const focused: PaneId | null = tab?.focused ?? null;
			if (focused === null || !(focused == event.pane)) { continue; }
		}
		if (event.kind == EventKind.TabsChanged) {
			const active = c.selection.selectedTab(s.workspace)?.id ?? null;
			s.sendTo(c, { kind: MessageKind.Event, event: {
				kind: EventKind.TabsChanged, tabs: event.tabs, active: active,
			} });
		} else {
			s.sendTo(c, { kind: MessageKind.Event, event: event });
		}
	}
}
