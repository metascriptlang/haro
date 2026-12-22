import { PaneId } from "../../workspace/tree";
import { HostId, HostPane } from "../../workspace/hosted";
import { noteWake } from "../stats";
import {
	ConfigChange,
	HostEvents,
} from "../components/features/terminal/paneModel";
import { LinkedHost, forgetContext } from "./linkedHost";
import { PaneHooks, WorkspaceView, focusedAt, hostOf } from "./view";

export function hooksOf(this v: WorkspaceView, id: HostPane): PaneHooks {
	const known = v.hooks.find((h: PaneHooks): boolean => h.id == id);
	if (known !== null) { return known; }
	const made: PaneHooks = {
		id,
		wake: null,
		menu: null,
		closeRequest: null,
		config: null,
	};
	v.hooks.push(made);
	return made;
}

export function focusedHooks(this v: WorkspaceView): PaneHooks | null {
	const id = v.focusedAt();
	return id === null ? null : v.hooksOf(id);
}

export function eventsFor(this v: WorkspaceView, id: HostPane): HostEvents {
	return {
		onWake: (handler: () => void): void => {
			v.hooksOf(id).wake = handler;
		},
		onMenu: (handler: (item: string) => void): void => {
			v.hooksOf(id).menu = handler;
		},
		onCloseRequest: (handler: () => void): void => {
			v.hooksOf(id).closeRequest = handler;
		},
		onConfig: (handler: (change: ConfigChange) => void): void => {
			v.hooksOf(id).config = handler;
		},
	};
}

export function forgetPane(this v: WorkspaceView, id: HostPane): void {
	v.hostOf(id.host)?.forgetContext(id.pane);
	v.hooks = v.hooks.filter((h: PaneHooks): boolean => !(h.id == id));
}

export function forgetPanesOf(this v: WorkspaceView, host: HostId): void {
	v.hooks = v.hooks.filter((h: PaneHooks): boolean => !(h.id.host == host));
}

export function wakeInProcessPanes(this v: WorkspaceView): void {
	for (const h of v.hooks) {
		const wake = h.wake;
		const host = v.hostOf(h.id.host);
		if (wake !== null && (host === null || host.inProcess)) { wake(); }
	}
}

export function wakePanes(
	this v: WorkspaceView,
	h: LinkedHost,
	ids: PaneId[],
): void {
	if (ids.length == 0) { return; }
	v.host.stats.noteWake(performance.now());
	for (const id of ids) {
		const wake = v.hooksOf({ host: h.id, pane: id }).wake;
		if (wake !== null) { wake(); }
	}
}
