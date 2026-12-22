import { flush } from "../../../../neon/src/core/runtime";
import { NeonEvent } from "../../../../neon/src/render/event";
import { FontChange } from "../../command/command";
import { CommandKind, activeSession } from "../../workspace/workspace";
import { measured, stepped } from "../cellFont";
import { notify } from "../components/features/terminal/paneModel";
import { dragTo, toggle } from "../components/features/sidebar/sidebarModel";
import { LinkedHost } from "./linkedHost";
import { countCells, resize } from "./paneAreaModel";
import { redraw, refitPanes } from "./redraw";
import { sendTo } from "./send";
import { WorkspaceView, focusedModel } from "./view";

function spareTaken(this v: WorkspaceView): boolean {
	return v.sidebar.shown() && v.app.sidebarTakesSpare();
}

export function laidOut(this v: WorkspaceView, e: NeonEvent): void {
	if (v.area.resize(e.width, e.height, v.spareTaken())) { v.relayout(); }
}

function takeCellSize(this v: WorkspaceView): void {
	const { cellPx, rowPx } = v.font;
	for (const h of v.hosts) {
		const p = h.panes;
		if (p.cellWidth == cellPx && p.cellHeight == rowPx) { continue; }
		p.cellWidth = cellPx;
		p.cellHeight = rowPx;
		v.area.refitAll = true;
	}
}

export function relayout(this v: WorkspaceView): void {
	const measured = v.font.measured();
	if (!measured.ok) {
		v.host.report.note(`font: ${measured.error}`);
		const text = `Haro could not measure the font: ${measured.error}`;
		v.focusedModel()?.notify(text);
		return;
	}
	if (!v.area.countCells(v.font, v.inset(), v.spareTaken())) { return; }
	v.takeCellSize();
	v.fitAll();
}

function fitServed(this v: WorkspaceView, h: LinkedHost): void {
	const session = h.w.activeSession();
	if (session !== null) {
		session.cols = v.area.cols;
		session.rows = v.area.rows;
	}
	h.link?.fit(v.area.cols, v.area.rows);
}

export function fitAll(this v: WorkspaceView): void {
	let served = false;
	for (const h of v.hosts) {
		if (h.inProcess) {
			v.sendTo(h, { kind: CommandKind.Fit });
		} else {
			served = true;
			v.fitServed(h);
		}
	}
	if (served) {
		v.refitPanes();
		v.redraw();
	}
}

export function toggleSidebar(this v: WorkspaceView): void {
	v.sidebar.toggle();
	flush();
}

export function resizeSidebar(this v: WorkspaceView, cols: int32): void {
	if (v.sidebar.dragTo(cols)) { flush(); }
}

export function stepFontSize(this v: WorkspaceView, change: FontChange): void {
	v.font.stepped(change);
	v.relayout();
}
