import { HostId, HostTab } from "../../workspace/hosted";
import {
	CommandKind,
	Tab,
	activeTab,
	sessionTabs,
	tabWith,
} from "../../workspace/workspace";
import { notify } from "../components/features/terminal/paneModel";
import { steppedPick } from "../components/features/hosts/hostDialogModel";
import { retryNow } from "./hostLink";
import { isLive, whyUnlinked } from "./linkedHost";
import { redraw, showHost } from "./redraw";
import { sendTo } from "./send";
import { renameTarget } from "./sidebarHosts";
import { WorkspaceView, focusedModel, hostOf, shownHost } from "./view";

export function selectTab(this v: WorkspaceView, id: HostTab): void {
	const h = v.hostOf(id.host);
	if (h === null || h.w.tabWith(id.tab) === null) { return; }
	v.showHost(h);
	v.sendTo(h, { kind: CommandKind.SelectTab, tab: id.tab });
}

function currentTabs(this v: WorkspaceView): HostTab[] {
	const h = v.shownHost();
	const active = h.w.activeTab();
	if (active === null) { return []; }
	return h.w.sessionTabs(active.session).map(
		(tab: Tab): HostTab => ({
			host: h.id,
			tab: tab.id,
		}),
	);
}

export function cycleTab(this v: WorkspaceView, by: int32): void {
	const all = v.currentTabs();
	if (all.length == 0) { return; }
	const h = v.shownHost();
	const active = h.w.active;
	const at =
		active === null
			? 0
			: all.findIndex((t: HostTab): boolean => t.tab == active) as int32;
	v.selectTab(all[steppedPick(at, by, all.length as int32)]);
}

export function gotoTab(this v: WorkspaceView, index: int32): void {
	const all = v.currentTabs();
	if (index < all.length) { v.selectTab(all[index]); }
}

export function newTabOn(this v: WorkspaceView, id: HostId): void {
	const h = v.hostOf(id);
	if (h === null) { return; }
	if (!h.inProcess && h.link === null) {
		v.retryNow(h);
		v.focusedModel()?.notify(`${h.whyUnlinked()}; connecting again`);
		return;
	}
	if (h.w.tabs.length > 0) {
		v.showHost(h);
	} else {
		v.pendingShow = h.id;
	}
	v.sendTo(h, { kind: CommandKind.NewTab });
}

export function beginTabRename(this v: WorkspaceView, at: HostTab): void {
	const tab = v.renameTarget(at);
	if (tab !== null) { v.setTabRename({ ...at, title: tab.title ?? "" }); }
}

export function renameActiveTab(this v: WorkspaceView): void {
	const h = v.shownHost();
	const tab = h.w.active;
	if (tab !== null) { v.beginTabRename({ host: h.id, tab }); }
}

export function cancelTabRename(this v: WorkspaceView): void {
	v.setTabRename(null);
	v.redraw();
}

export function setTabTitle(
	this v: WorkspaceView,
	at: HostTab,
	title: string | null,
): void {
	const h = v.hostOf(at.host);
	if (h === null || !h.isLive() || h.w.tabWith(at.tab) === null) { return; }
	v.sendTo(h, {
		kind: CommandKind.RenameTab,
		tab: at.tab,
		title: title == "" ? null : title,
	});
	v.cancelTabRename();
}
