import { PixelRatio } from "../../../../neon/src/api/pixelRatio";
import {
	MeasureError,
	MeasureRect,
	ViewHandle,
} from "../../../../neon/src/components/primitives";
import { flush } from "../../../../neon/src/core/runtime";
import { NeonEvent, neonEvent } from "../../../../neon/src/render/event";
import { HostNode, mockHost, mockNode } from "../../../../neon/src/render/host";
import { AppCommandKind } from "../../command/command";
import { defaults } from "../../config/config";
import { Axis, PaneId, Placed } from "../../workspace/tree";
import {
	CommandKind,
	activeSession,
	sessionWith,
} from "../../workspace/workspace";
import { ConfigOutcome } from "../components/features/terminal/paneModel";
import { registerChromeFont } from "../components/ui/chromeText";
import { paneOf } from "../panes";
import { CHROME_FONT_FAMILY } from "../theme";
import { run } from "./commands";
import { fitAll, laidOut, toggleSidebar } from "./fit";
import { detachPanes } from "./hostLink";
import { connect } from "./lifecycle";
import { LinkState } from "./linkedHost";
import { quit } from "./quit";
import { redraw } from "./redraw";
import { send, sendTo } from "./send";
import { surface } from "./surface";
import { primary, shownHost } from "./view";
import {
	Notes,
	attachedView,
	cleanUp,
	closeAll,
	fakeWithTwoPanes,
	freshPath,
	openView,
	runningIds,
	treeIds,
	twoHosts,
	until,
} from "./workspaceTestSupport";

test "closing the lower of two stacked server panes grows the upper pane's terminal to the tab's height" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const notes = new Notes();
	const v = await attachedView(notes, path);
	v.send({
		kind: CommandKind.Split,
		pane: 2 as PaneId,
		axis: Axis.Stacked,
		before: false,
	});
	assert await until(
		(): boolean => runningIds(v) == "1,2,3" && treeIds(v) == "1,2,3",
	);
	v.send({ kind: CommandKind.ClosePane, pane: 3 as PaneId });
	assert await until(
		(): boolean => runningIds(v) == "1,2" && treeIds(v) == "1,2",
	);
	const upper = v
		.layout()
		.panes.find((p: Placed): boolean => p.pane.id == (2 as PaneId));
	assert upper !== undefined && upper.rect.rows == v.layout().rows,
		`${upper?.rect.rows} of ${v.layout().rows}`;
	const model = v.primary().panes.paneOf(2 as PaneId)?.model ?? null;
	assert await until(
		(): boolean =>
			model !== null && upper !== undefined && model.rows == upper.rect.rows,
	),
		`grid ${model?.rows} rows, rect ${upper?.rect.rows}`;
	await v.detachPanes();
	fake.close();
	cleanUp(path);
}

test "a resize refits selected sessions before any server answers and preserves other sessions" {
	const t = await twoHosts();
	const v = t.v;
	const b = t.build;
	assert await until(
		(): boolean =>
			b.state == LinkState.Connected && b.panes.running.length == 2,
	);
	const local = v.primary();
	const first = local.w.tabs[0].id;
	v.sendTo(local, { kind: CommandKind.NewSession, name: "Background" });
	assert await until((): boolean => local.w.sessions.length == 2);
	const background = local.w.sessions[1].id;
	v.run({
		kind: AppCommandKind.SelectTab,
		tab: { host: local.id, tab: first },
	});
	assert await until((): boolean => {
		const active = local.w.active;
		return active !== null && active == first;
	});
	const backgroundCols = local.w.sessionWith(background)?.cols ?? 0;
	const backgroundRows = local.w.sessionWith(background)?.rows ?? 0;
	assert backgroundCols > 0 && backgroundRows > 0;
	v.area.cols = 160;
	v.area.rows = 48;
	v.fitAll();
	assert local.w.sessionWith(background)?.cols == backgroundCols;
	assert local.w.sessionWith(background)?.rows == backgroundRows;
	const wide = v.area.cols;
	for (const h of [local, b]) {
		const selected = h.w.activeSession();
		assert selected !== null &&
			selected.cols == v.area.cols &&
			selected.rows == v.area.rows;
		for (const tab of h.w.tabs) {
			const owner = h.w.sessionWith(tab.session);
			if (owner === null) { throw new Error("tab has no session"); }
			for (const p of tab.layout(owner.cols, owner.rows, h.w.dividerCells)) {
				const shown = h.panes.paneOf(p.pane.id);
				assert shown !== null &&
					shown.model.cols == p.rect.cols &&
					shown.model.rows == p.rect.rows,
					`${h.label} pane ${p.pane.id as int32}: ` +
						`${shown?.model.cols ?? -1}x${shown?.model.rows ?? -1} != ` +
						`${p.rect.cols}x${p.rect.rows} of ${wide}`;
			}
		}
	}
	await closeAll(t);
}

test "cursor uses the mounted terminal's position when chrome moves" {
	const t = await twoHosts();
	const v = t.v;
	try {
		assert await until(
			(): boolean =>
				t.build.state == LinkState.Connected &&
				t.build.panes.running.length == 2,
		);
		const e = neonEvent("layout");
		e.width = 800;
		e.height = 450;
		registerChromeFont();
		v.font.setFontFamily(CHROME_FONT_FAMILY);
		flush();
		v.laidOut(e);
		v.redraw();
		const h = v.shownHost();
		if (h === null) { throw new Error("no shown host"); }
		const first = v.layout().panes[0];
		const model = h.panes.paneOf(first.pane.id)?.model ?? null;
		if (model === null) { throw new Error("no first pane model"); }
		let left: float64 = 210;
		let top: float64 = 87;
		const gridHost = mockHost();
		gridHost.measureInWindow = (_node: HostNode): Result<
			MeasureRect,
			MeasureError
		> =>
			Result.ok({
				x: left,
				y: top,
				width: 240,
				height: 400,
			});
		model.grid = new ViewHandle(
			gridHost,
			mockNode("view") as unknown as HostNode,
			(): boolean => true,
		);
		v.setConfig({ ...v.config(), padding: 9 });
		flush();
		v.redraw();
		assert model.left() == left;
		assert model.top() == top;
		left += 17;
		top += 11;
		v.redraw();
		assert model.left() == left;
		assert model.top() == top;
	} finally {
		await closeAll(t);
	}
}

test "a shown sidebar takes the pane area's spare width, so the pane area holds whole cells" {
	const t = await twoHosts();
	const v = t.v;
	try {
		assert await until((): boolean => t.build.state == LinkState.Connected);
		registerChromeFont();
		v.font.setFontFamily(CHROME_FONT_FAMILY);
		v.app = { ...v.app, sidebarTakesSpare: (): boolean => true };
		assert v.sidebar.shown();
		const area = (width: float64): NeonEvent => {
			const e = neonEvent("layout");
			e.width = width;
			e.height = 450;
			return e;
		};
		v.laidOut(area(803.25));
		const cell = v.font.metrics.cellWidth();
		const spare = v.area.spare();
		const cols = v.area.cols;
		assert cell > 0 && spare >= 0 && spare < cell, `${spare} of ${cell}`;
		v.laidOut(area(803.25 - spare));
		assert v.area.cols == cols && Math.abs(v.area.spare() - spare) < 0.001,
			`${v.area.cols}/${cols} ${v.area.spare()}/${spare}`;
		assert Math.abs(803.25 - spare - 2 * v.inset() - cols * cell) < 0.001,
			`spare ${spare} inset ${v.inset()} cols ${cols} cell ${cell} ` +
				`ratio ${PixelRatio.get()}`;
		v.toggleSidebar();
		v.laidOut(area(803.25 + 268));
		assert v.area.spare() == 0;
	} finally {
		await closeAll(t);
	}
}

test "a dragged sidebar width stays through a config reload until the config changes it" {
	const notes = new Notes();
	const v = openView(notes);
	try {
		v.connect();
		const h = v.surface();
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 0 });
		assert h.sidebarCols() == 1;
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 9999 });
		assert h.sidebarCols() == 200;
		h.run({ kind: AppCommandKind.ResizeSidebar, cols: 30 });
		registerChromeFont();
		const family = CHROME_FONT_FAMILY;
		let padded = defaults();
		padded.padding = 3;
		notes.configured({
			outcome: ConfigOutcome.Loaded,
			config: padded,
			family: family,
			error: "",
		});
		assert h.sidebarCols() == 30, `${h.sidebarCols()}`;
		let wider = defaults();
		wider.sidebarWidth = 40;
		notes.configured({
			outcome: ConfigOutcome.Loaded,
			config: wider,
			family: family,
			error: "",
		});
		assert h.sidebarCols() == 40, `${h.sidebarCols()}`;
	} finally {
		await v.quit();
	}
}
