import { PaneTitle } from "../../config/config";
import { PaneId, Placed } from "../../workspace/tree";
import { HostId } from "../../workspace/hosted";
import { activeTab } from "../../workspace/workspace";
import { paneOf, refit } from "../panes";
import { placeCursor } from "../components/features/terminal/paneLayout";
import {
	FrameLayout,
	frameOf,
} from "../components/features/workspace/frameLayout";
import { PaneMenuTarget } from "../components/features/workspace/paneMenu";
import { visible } from "../components/features/hosts/hostDialogModel";
import {
	LinkedHost,
	anyBelled,
	paneLabelOf,
	placedPanes,
	runningIds,
} from "./linkedHost";
import { showHosts } from "./sidebarHosts";
import { WorkspaceView, focusedModel, isShown, show, shownHost } from "./view";

function hostWithTabs(this v: WorkspaceView): LinkedHost | null {
	const shown = v.shownHost();
	if (shown.w.tabs.length > 0) { return shown; }
	return v.hosts.find((h: LinkedHost): boolean => h.w.tabs.length > 0);
}

function paneTitle(this v: WorkspaceView, h: LinkedHost, id: PaneId): string {
	return v.config().paneTitle == PaneTitle.None ? "" : h.paneLabelOf(id);
}

function menuTargetGone(
	menu: PaneMenuTarget,
	shown: HostId,
	f: FrameLayout,
): boolean {
	return (
		menu.at.host != shown ||
		!f.panes.some((p: Placed): boolean => p.pane.id == menu.at.pane)
	);
}

export function redraw(this v: WorkspaceView): void {
	const h = v.hostWithTabs();
	if (h !== null && !v.isShown(h)) { v.show(h.id); }
	const tab = h?.w.activeTab() ?? null;
	if (h === null || tab === null) {
		v.setPaneMenu(null);
		v.showHosts();
		return;
	}
	const f = frameOf(
		tab,
		v.cols,
		v.rows,
		h.w.dividerCells,
		(id: PaneId): string => v.paneTitle(h, id),
	);
	const menu = v.paneMenu();
	if (menu !== null && menuTargetGone(menu, h.id, f)) { v.setPaneMenu(null); }
	v.setLayout(f);
	v.showHosts();
	for (const p of f.panes) { h.panes.paneOf(p.pane.id)?.model.placeCursor(); }
	const focused = v.focusedModel();
	if (focused === null) { return; }
	v.host.setTitle(focused.title, h.anyBelled(h.runningIds()));
	v.giveKeyboardToPane();
}

export function showHost(this v: WorkspaceView, h: LinkedHost): void {
	if (v.isShown(h)) { return; }
	v.show(h.id);
	v.redraw();
}

export function refitPanes(this v: WorkspaceView): void {
	v.refitAll = false;
	for (const h of v.hosts) {
		for (const tab of h.w.tabs) {
			for (const p of h.placedPanes(tab)) { h.panes.refit(p.pane.id, p.rect); }
		}
	}
}

export function builtInOwnsKeyboard(this v: WorkspaceView): boolean {
	return (
		v.confirm.visible() ||
		v.hostDialog.visible() ||
		v.tabRename() !== null ||
		v.paneMenu() !== null ||
		v.agentFinder() !== null
	);
}

export function paneOwnsKeyboard(this v: WorkspaceView): boolean {
	return !v.builtInOwnsKeyboard() && !v.guestPopupOpen();
}

export function giveKeyboardToPane(this v: WorkspaceView): void {
	if (v.paneOwnsKeyboard()) { v.focusedModel()?.grid?.focus(); }
}
