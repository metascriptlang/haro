import { exit } from "std/process";
import { Action } from "../../input/bindings";
import {
	WorkspaceView,
	closeShells,
	confirmed,
	primary,
	shownHost,
} from "../workspaceView";
import { Tally, checked, dump, pause, report, shows, until } from "./probe";
import { act, focusedId, modelOf, rectOf } from "./window";

async function typedInto(
	t: Tally,
	v: WorkspaceView,
	id: int32,
	command: string,
	wanted: string,
): Promise<void> {
	const m = modelOf(v, id);
	if (m === null) {
		t.checked(false, `pane ${id} runs a shell to type into`);
		return;
	}
	m.io.text(`${command}\r`, performance.now());
	const shown = await until((): boolean => {
		const now = modelOf(v, id);
		return now !== null && now.view.shows(wanted);
	});
	t.checked(shown, `pane ${id} shows "${wanted}" after "${command}"`);
	if (!shown) {
		m.view.dump(`pane ${id}`);
	}
}

async function splitting(t: Tally, v: WorkspaceView): Promise<void> {
	act(v, Action.SplitRight);
	t.checked(
		await until((): boolean => focusedId(v) == 2 && modelOf(v, 2) !== null),
		"split right opens pane 2 and focuses it",
	);
	act(v, Action.SplitDown);
	t.checked(
		await until((): boolean => focusedId(v) == 3 && modelOf(v, 3) !== null),
		"split down opens pane 3 under pane 2 and focuses it",
	);
	const left = rectOf(v, 1);
	const top = rectOf(v, 2);
	const below = rectOf(v, 3);
	const divider = v.shownHost().w.dividerCells;
	t.checked(
		left !== null &&
			top !== null &&
			below !== null &&
			left.cols + divider.cols + top.cols == v.area.cols &&
			top.rows + divider.rows + below.rows == v.area.rows &&
			below.x == top.x,
		`three panes tile ${v.area.cols}x${v.area.rows} cells around their dividers`,
	);
	t.checked(v.layout().segments.length > 0, "the frame draws dividers");
	const _settled = await pause(1500);
	await typedInto(t, v, 2, "echo hi-2", "hi-2");
	await typedInto(t, v, 3, "echo hi-3", "hi-3");
	const m3 = modelOf(v, 3);
	t.checked(
		m3 !== null &&
			below !== null &&
			m3.cols == below.cols &&
			m3.rows == below.rows,
		"pane 3's grid is its cell rect",
	);
}

async function zooming(t: Tally, v: WorkspaceView): Promise<void> {
	act(v, Action.TogglePaneZoom);
	t.checked(
		await until((): boolean => v.layout().panes.length == 1),
		"zoom shows only the focused pane",
	);
	const zoomed = rectOf(v, 3);
	t.checked(
		zoomed !== null && zoomed.cols == v.area.cols && zoomed.rows == v.area.rows,
		"the zoomed pane fills the tab",
	);
	act(v, Action.TogglePaneZoom);
	t.checked(
		await until((): boolean => v.layout().panes.length == 3),
		"zoom off shows all three panes again",
	);
}

async function tabbing(t: Tally, v: WorkspaceView): Promise<void> {
	act(v, Action.NewTab);
	t.checked(
		await until(
			(): boolean => v.primary().w.tabs.length == 2 && modelOf(v, 4) !== null,
		),
		"a new tab opens pane 4",
	);
	t.checked(
		v.tabs()[0].tabs.length == 2 && v.tabs()[0].tabs[1].active,
		"the sidebar lists two tabs, the new one active",
	);
	await typedInto(t, v, 4, "echo hi-4", "hi-4");
	act(v, Action.PreviousTab);
	t.checked(
		await until(
			(): boolean => v.layout().panes.length == 3 && focusedId(v) == 3,
		),
		"previous tab shows the first tab's three panes, pane 3 focused",
	);
	act(v, Action.GotoTab2);
	t.checked(
		await until((): boolean => focusedId(v) == 4),
		"goto tab 2 focuses pane 4",
	);
	act(v, Action.ClosePane);
	t.checked(
		await until(
			(): boolean => v.primary().w.tabs.length == 1 && modelOf(v, 4) === null,
		),
		"closing an idle shell's pane closes it at once, and its tab with it",
	);
	t.checked(!v.confirm.visible(), "no dialog asked for an idle shell");
}

async function closingBusy(t: Tally, v: WorkspaceView): Promise<void> {
	const busy = modelOf(v, 3);
	if (busy !== null) {
		busy.io.text("sleep 30\r", performance.now());
	}
	const _started = await pause(1000);
	act(v, Action.ClosePane);
	t.checked(
		await until((): boolean => v.confirm.visible()),
		"closing a pane running sleep asks first",
	);
	t.checked(modelOf(v, 3) !== null, "the asked pane still runs");
	v.confirmed();
	t.checked(
		await until((): boolean => modelOf(v, 3) === null && !v.confirm.visible()),
		"confirming closes the pane",
	);
	t.checked(
		await until((): boolean => v.layout().panes.length == 2),
		"the closed pane's sibling takes its place",
	);
	const grown = rectOf(v, 2);
	t.checked(
		grown !== null && grown.rows == v.area.rows,
		`pane 2 grows to the tab's ${v.area.rows} rows once the pane below it closes`,
	);
	const m2 = modelOf(v, 2);
	t.checked(
		await until(
			(): boolean => m2 !== null && grown !== null && m2.rows == grown.rows,
		),
		"pane 2's grid grows with its cell rect",
	);
	if (m2 !== null) {
		console.log(
			`smoke-panes: pane 2 rect ${grown?.cols}x${grown?.rows} ` +
				`grid ${m2.cols}x${m2.rows}`,
		);
	}
}

export async function smokePanes(
	v: WorkspaceView,
	stop: () => void,
): Promise<void> {
	const t: Tally = { failed: 0 };
	t.checked(
		await until((): boolean => v.area.cols > 0 && v.primary().panes.cellWidth > 0),
		"the window laid out a grid of cells",
	);
	const _prompt = await pause(1500);
	await typedInto(t, v, 1, "echo hi-1", "hi-1");
	await splitting(t, v);
	await zooming(t, v);
	await tabbing(t, v);
	await closingBusy(t, v);
	const code = t.report("smoke-panes");
	await v.closeShells();
	stop();
	exit(code);
}
