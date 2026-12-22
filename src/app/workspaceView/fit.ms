import { flush } from "../../../../neon/src/core/runtime";
import { NeonEvent } from "../../../../neon/src/render/event";
import { PixelRatio } from "../../../../neon/src/api/pixelRatio";
import { MAX_SIDEBAR_WIDTH } from "../../config/config";
import { FontChange } from "../../command/command";
import { gridSize } from "../../grid/size";
import { CommandKind, activeSession } from "../../workspace/workspace";
import { measured, stepped } from "../cellFont";
import { notify } from "../components/features/terminal/paneModel";
import { LinkedHost } from "./linkedHost";
import { redraw, refitPanes } from "./redraw";
import { sendTo } from "./send";
import { WorkspaceView, focusedModel } from "./view";

function spareTaken(this v: WorkspaceView): boolean {
	return v.sidebarShown() && v.sidebarTakesSpare();
}

export function laidOut(this v: WorkspaceView, e: NeonEvent): void {
	if (e.width <= 0 || e.height <= 0) { return; }
	if (e.width == v.areaWidth && e.height == v.areaHeight) { return; }
	v.areaWidth = e.width;
	v.areaHeight = e.height;
	v.spareMeasured = v.spareTaken() ? v.spare() : 0;
	v.relayout();
}

function takeCellSize(this v: WorkspaceView): void {
	const { cellPx, rowPx } = v.font;
	for (const h of v.hosts) {
		const p = h.panes;
		if (p.cellWidth == cellPx && p.cellHeight == rowPx) { continue; }
		p.cellWidth = cellPx;
		p.cellHeight = rowPx;
		v.refitAll = true;
	}
}

function spareAcross(this v: WorkspaceView, across: float32): number {
	if (!v.spareTaken()) { return 0; }
	const used = (v.cols as number) * v.font.metrics.cellWidth();
	return Math.max((across as number) - used, 0);
}

export function relayout(this v: WorkspaceView): void {
	const measured = v.font.measured();
	if (!measured.ok) {
		v.host.report.note(`font: ${measured.error}`);
		const text = `Haro could not measure the font: ${measured.error}`;
		v.focusedModel()?.notify(text);
		return;
	}
	if (v.areaWidth <= 0) { return; }
	const margins = 2 * v.inset();
	const width = v.areaWidth + v.spareMeasured - margins;
	const across = Math.max(width, 0) as float32;
	const down = Math.max(v.areaHeight - margins, 0) as float32;
	const size = gridSize(
		PixelRatio.getPixelSizeForLayoutSize(across) as int32,
		PixelRatio.getPixelSizeForLayoutSize(down) as int32,
		v.font.cellPx,
		v.font.rowPx,
	);
	if (!size.ok) { return; }
	v.takeCellSize();
	v.cols = size.value[0];
	v.rows = size.value[1];
	v.setSpare(v.spareAcross(across));
	v.fitAll();
}

function fitServed(this v: WorkspaceView, h: LinkedHost): void {
	const session = h.w.activeSession();
	if (session !== null) {
		session.cols = v.cols;
		session.rows = v.rows;
	}
	h.link?.fit(v.cols, v.rows);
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
	v.setSidebarToggled(!v.sidebarShown());
	flush();
}

export function resizeSidebar(this v: WorkspaceView, cols: int32): void {
	const fitted = Math.min(Math.max(cols, 1), MAX_SIDEBAR_WIDTH as int32);
	if (fitted == v.chrome().sidebarCols) { return; }
	v.setChrome({ ...v.chrome(), sidebarCols: fitted });
	flush();
}

export function stepFontSize(this v: WorkspaceView, change: FontChange): void {
	v.font.stepped(change);
	v.relayout();
}
