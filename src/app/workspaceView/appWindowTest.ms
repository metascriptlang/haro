import { PixelRatio } from "../../../../neon/src/api/pixelRatio";
import {
	MeasureError,
	MeasureRect,
	ViewHandle,
} from "../../../../neon/src/components/primitives";
import { realpath, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { homeDir } from "std/os";
import { cwd } from "std/process";
import { flush } from "../../../../neon/src/core/runtime";
import { DevNode } from "../../../../neon/src/devtools/driver";
import { VoidHost, familyFont } from "../../../../neon/src/platform/void/host";
import {
	WindowArea,
	windowHost,
	windowNode,
} from "../../../../neon/src/platform/void/windowHost";
import { NeonEvent, neonEvent } from "../../../../neon/src/render/event";
import {
	HostNode,
	mockHost,
	mockNode,
	render,
} from "../../../../neon/src/render/host";
import { FontId } from "../../../../void/src/void2d/font";
import { AppCommandKind } from "../../command/command";
import { defaults } from "../../config/config";
import { Action } from "../../input/bindings";
import { narrowestFullCols } from "../../surface/surface";
import { HostPane } from "../../workspace/hosted";
import { Axis, PaneId, Placed } from "../../workspace/tree";
import {
	CommandKind,
	activeSession,
	sessionWith,
} from "../../workspace/workspace";
import { ConfigOutcome } from "../components/features/terminal/paneModel";
import { App } from "../app";
import { Closing, ask } from "../components/features/confirm/confirmModel";
import { HostAsk } from "../components/features/hosts/hostDialogModel";
import { registerChromeFont } from "../components/ui/chromeText";
import { paneOf } from "../panes";
import { CHROME_FONT_FAMILY } from "../theme";
import { UserViews } from "../views/userViews";
import { close, reload } from "../views/reload";
import { run, windowAction } from "./commands";
import { fitAll, laidOut, toggleSidebar } from "./fit";
import { askHost } from "./hostDialogCommands";
import { detachPanes } from "./hostLink";
import { connect } from "./lifecycle";
import { LinkState } from "./linkedHost";
import { quit } from "./quit";
import { redraw } from "./redraw";
import { send, sendTo } from "./send";
import { surface } from "./surface";
import {
	WindowHost,
	WorkspaceView,
	focusedModel,
	paneAt,
	primary,
	shownHost,
} from "./view";
import {
	Notes,
	attachedView,
	cleanUp,
	closeAll,
	dialledView,
	fakeWithTwoPanes,
	focusedIs,
	freshPath,
	openView,
	runningIds,
	seqOf,
	shows,
	testHost,
	treeIds,
	twoHosts,
	until,
} from "./workspaceTestSupport";

function chromeWindowFont(): FontId {
	const font = familyFont(CHROME_FONT_FAMILY, 400, false);
	if (!font.ok) {
		throw new Error(`chrome window font: ${font.error.toString()}`);
	}
	return font.value;
}

function chromeHost(): WindowHost {
	registerChromeFont();
	const host = testHost(new Notes());
	host.fontFamily = CHROME_FONT_FAMILY;
	return host;
}

interface MountedApp {
	vh: VoidHost;
	dispose: () => void;
}

function mountApp(v: WorkspaceView, views: UserViews | null): MountedApp {
	let area: WindowArea | null = null;
	const window = windowHost({
		name: "app-window-test",
		font: chromeWindowFont(),
		family: CHROME_FONT_FAMILY,
		pixelWidth: (): int32 => 900,
		pixelHeight: (): int32 => 600,
		requestFrame: (): void => {},
		dirty: (): void => {},
		setImeRect: (x: int32, y: int32, w: int32, h: int32): void => {},
		setCursor: null,
		opened: (a: WindowArea): void => {
			area = a;
		},
		released: (a: WindowArea): void => {},
	});
	const dispose = render(
		(h, parent, before): void => App(v, views)(h, parent, before),
		window,
		windowNode("window"),
	);
	const opened = area as WindowArea | null;
	if (opened === null) { throw new Error("the window did not open"); }
	return { vh: opened.vh, dispose };
}

function viewsFrom(file: string): UserViews {
	const repo = cwd();
	return new UserViews({
		file,
		api: `${repo}/assets/haro`,
		neon: realpath(`${repo}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	});
}

function viewText(node: DevNode, text: string): DevNode | null {
	if (node.tag === "text" && node.text === text) { return node; }
	for (const child of node.children) {
		const found = viewText(child, text);
		if (found !== null) { return found; }
	}
	return null;
}

function emptyTexts(node: DevNode): int32 {
	let count: int32 =
		node.tag !== "view" && node.text === "" && node.children.length == 0
			? 1
			: 0;
	for (const child of node.children) { count += emptyTexts(child); }
	return count;
}

test "window and guest notifications use the toast override without taking terminal keys" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const host = chromeHost();
	const stock: string[] = [];
	host.notify = (title: string, body: string, silent: boolean): void => {
		stock.push(`${title}: ${body}`);
	};
	const v = await dialledView(host, path);
	const file = join(dirname(path), "views.ms");
	const views = viewsFrom(file);
	let dispose: () => void = (): void => {};
	try {
		assert writeFile(file, `import {
	HaroViews, NeonNode, NeonEvent, Text, Pressable, ViewProps, ToastProps,
	notify, dismissToast,
} from "haro/views";
function Toast(props: ViewProps): NeonNode {
	const decoded = JSON.parse<ToastProps>(props.input ?? "{}");
	if (!decoded.ok) { throw new Error(decoded.error); }
	const toast = decoded.value;
	return <Pressable style={{height: 32}} onPress={(e: NeonEvent): void => {
		dismissToast(toast.id);
		if (toast.title === "Window") { notify("Guest", "message"); }
	}}><Text>{toast.title + ": " + toast.body}</Text></Pressable>;
}
export const views: HaroViews = { toast: Toast };
`).ok;
		const app = mountApp(v, views);
		dispose = app.dispose;
		const vh = app.vh;
		const draw = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
			vh.layout(900.0, 600.0);
		};
		v.app.notify("Before", "stock", false);
		assert stock.join(",") === "Before: stock";
		const loaded = views.reload();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		assert await until((): boolean => {
			draw();
			return focusedIs(v, 2) && v.focusedModel()?.grid !== null;
		});
		v.redraw();
		draw();
		const typeZ = (): void => {
			const key = neonEvent("keydown");
			key.code = "KeyZ";
			key.key = "KeyZ";
			key.text = "z";
			vh.keyDown(key);
			draw();
		};
		const before = seqOf(fake, 2);
		typeZ();
		assert await until((): boolean => seqOf(fake, 2) == before + 1),
			"the pane takes keys before any toast";
		v.app.notify("Window", "message", false);
		draw();
		assert stock.length == 1;
		const item = viewText(vh.snapshot(), "Window: message");
		assert item !== null;
		if (item === null) { return; }
		assert item.w > 0 && item.h > 0, `toast bounds: ${item.w}x${item.h}`;
		const x = item.x + item.w / 2;
		const y = item.y + item.h / 2;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		draw();
		assert viewText(vh.snapshot(), "Window: message") === null;
		assert viewText(vh.snapshot(), "Guest: message") !== null;
		typeZ();
		assert await until((): boolean => seqOf(fake, 2) == before + 2),
			"the pane keeps keys after a toast click";
		assert writeFile(file, `import { HaroViews } from "haro/views";
export const views: HaroViews = {};
`).ok;
		const removed = views.reload();
		assert removed.ok, removed.ok ? "" : removed.error;
		draw();
		assert viewText(vh.snapshot(), "Guest: message") === null;
		v.app.notify("After", "stock", false);
		assert stock.join(",") === "Before: stock,After: stock";
	} finally {
		dispose();
		views.close();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

test "a pane split on a server draws its cursor trail layer as soon as it runs, as a remounted pane does" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const host = chromeHost();
	const v = await dialledView(host, path);
	let dispose: () => void = (): void => {};
	try {
		const app = mountApp(v, null);
		dispose = app.dispose;
		const vh = app.vh;
		const draw = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
		};
		assert await until((): boolean => {
			draw();
			return runningIds(v) == "1,2";
		});
		v.windowAction(Action.SplitRight);
		assert await until((): boolean => {
			draw();
			return runningIds(v) == "1,2,3" && v.layout().panes.length == 3;
		});
		draw();
		const split = emptyTexts(vh.snapshot());
		v.windowAction(Action.TogglePaneZoom);
		assert await until((): boolean => {
			draw();
			return v.layout().panes.length == 1;
		});
		v.windowAction(Action.TogglePaneZoom);
		assert await until((): boolean => {
			draw();
			return v.layout().panes.length == 3;
		});
		draw();
		const remounted = emptyTexts(vh.snapshot());
		assert split == remounted,
			`the split pane's trail layer is missing: ${split} layers ` +
				`after the split, ${remounted} after a remount`;
	} finally {
		dispose();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

test "a guest terminal menu targets the clicked pane and leaves the stock menu available" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const host = chromeHost();
	const v = await dialledView(host, path);
	const file = join(dirname(path), "views.ms");
	const views = viewsFrom(file);
	let dispose: () => void = (): void => {};
	try {
		assert writeFile(file, `import {
	HaroViews, NeonNode, NeonEvent, Text, Pressable, ViewProps,
	TerminalMenuProps,
} from "haro/views";
import { AppCommandKind } from "haro/surface";
function Menu(props: ViewProps): NeonNode {
	const decoded = JSON.parse<TerminalMenuProps>(props.input ?? "{}");
	if (!decoded.ok) { throw new Error(decoded.error); }
	const target = decoded.value;
	return <Pressable style={{height: 32}} onPress={(e: NeonEvent): void => {
		props.haro.run({ kind: AppCommandKind.DismissPaneMenu });
		props.haro.run({
			kind: AppCommandKind.SwapPanes, pane: target.at, target: target.active,
		});
	}}><Text>
		{\`Swap pane \${target.at.pane as int32} with \${target.active as int32}\`}
	</Text></Pressable>;
}
export const views: HaroViews = { terminalMenu: Menu };
`).ok;
		const errors: string[] = [];
		views.onError = (message: string): void => {
			errors.push(message);
		};
		const loaded = views.reload();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const app = mountApp(v, views);
		dispose = app.dispose;
		const vh = app.vh;
		const layout = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
			vh.layout(900.0, 600.0);
		};
		const clicked: HostPane = { host: v.primary().id, pane: 1 as PaneId };
		assert await until((): boolean => {
			layout();
			return focusedIs(v, 2) && v.paneAt(clicked)?.model.grid !== null;
		});
		const grid = v.paneAt(clicked)!.model.grid!;
		const open = (): void => {
			const rect = grid.getBoundingClientRect();
			assert rect.width > 0 && rect.height > 0;
			const x = (rect.x + rect.width / 2) as float32;
			const y = (rect.y + rect.height / 2) as float32;
			vh.pointerDown(x, y, 2);
			vh.pointerUp(x, y, 2);
			layout();
			const target = v.paneMenu.target();
			assert target !== null &&
				target.at.host == clicked.host &&
				target.at.pane == clicked.pane &&
				focusedIs(v, 2);
		};
		open();
		const label = "Swap pane 1 with 2";
		assert viewText(vh.snapshot(), label) !== null, errors.join("\n");
		assert viewText(vh.snapshot(), "Split right") === null;
		const escape = neonEvent("keydown");
		escape.code = "Escape";
		vh.keyDown(escape);
		layout();
		assert !v.paneMenu.visible();
		open();
		const item = viewText(vh.snapshot(), label);
		assert item !== null;
		if (item === null) { return; }
		const x = item.x + item.w / 2;
		const y = item.y + item.h / 2;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		layout();
		assert !v.paneMenu.visible(), errors.join("\n");
		assert await until((): boolean => treeIds(v) == "2,1");
		assert v.paneAt(clicked)!.model.grid === grid;
		open();
		assert writeFile(file, `import { HaroViews } from "haro/views";
export const views: HaroViews = {};
`).ok;
		const removed = views.reload();
		assert removed.ok, removed.ok ? "" : removed.error;
		layout();
		assert viewText(vh.snapshot(), label) === null;
		assert viewText(vh.snapshot(), "Split right") !== null;
		assert v.paneAt(clicked)!.model.grid === grid;
		assert errors.length == 0, errors.join("\n");
	} finally {
		dispose();
		views.close();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

test "guest popup Escape stays above terminal input across redraw and stock dialogs" {
	const path = freshPath();
	const fake = fakeWithTwoPanes(path);
	const host = chromeHost();
	const v = await dialledView(host, path);
	const file = join(dirname(path), "views.ms");
	const views = viewsFrom(file);
	let dispose: () => void = (): void => {};
	try {
		assert writeFile(file, `import {
	HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps,
	openOverlay,
} from "haro/views";
function Popup(props: ViewProps): NeonNode {
	return <View><Text>{props.popupId ?? "?"}</Text></View>;
}
function Launcher(props: ViewProps): NeonNode {
	return <Pressable style={{width: 140, height: 32}}
		onPress={(e: NeonEvent): void => {
		const first = openOverlay({ view: "popup", width: 200, modal: true });
		const second = openOverlay({ view: "popup", kind: "popup", width: 120 });
	}}><Text>Launch guest popups</Text></Pressable>;
}
export const views: HaroViews = { topBar: Launcher, popup: Popup };
`).ok;
		const errors: string[] = [];
		views.onError = (message: string): void => {
			errors.push(message);
		};
		const loaded = views.reload();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const app = mountApp(v, views);
		dispose = app.dispose;
		const vh = app.vh;
		const layout = (): void => {
			flush();
			vh.layout(900.0, 600.0);
			flush();
		};
		const press = (code: string, text: string = ""): void => {
			const e = neonEvent("keydown");
			e.code = code;
			e.key = code;
			e.text = text;
			vh.keyDown(e);
			layout();
		};
		assert await until((): boolean => {
			layout();
			return v.focusedModel()?.grid !== null && v.focusedModel() !== null;
		});
		v.redraw();
		layout();
		const pane = v.layout().focused as int32;
		const before = seqOf(fake, pane);
		press("KeyZ", "z");
		assert await until((): boolean => seqOf(fake, pane) == before + 1);
		const launcher = viewText(vh.snapshot(), "Launch guest popups");
		assert launcher !== null, errors.join("\n");
		if (launcher === null) { return; }
		const x = launcher.x + launcher.w / 2.0;
		const y = launcher.y + launcher.h / 2.0;
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		layout();
		assert views.popups().length == 2, errors.join("\n");
		const dialog = viewText(vh.snapshot(), "p0");
		const popup = viewText(vh.snapshot(), "p1");
		assert dialog !== null && popup !== null;
		if (dialog === null || popup === null) { return; }
		assert Math.abs(dialog.x - 351.0) <= 2.0 &&
			Math.abs(dialog.y + dialog.h / 2.0 - 300.0) <= 2.0,
			`a dialog sits in the middle: ${dialog.x},${dialog.y} ` +
				`${dialog.w}x${dialog.h}`;
		assert Math.abs(popup.x - (x + 1.0)) <= 2.0 &&
			Math.abs(popup.y - (y + 1.0)) <= 2.0,
			`a popup opens at the pointer ${x},${y}: ${popup.x},${popup.y}`;
		v.redraw();
		layout();
		v.askHost();
		layout();
		assert v.hostDialog.ask() == HostAsk.Pick;
		press("Escape");
		assert v.hostDialog.ask() == HostAsk.Closed,
			"Escape closes the stock host picker";
		assert views.popups().length == 2;
		v.run({ kind: AppCommandKind.AddHost });
		layout();
		assert v.hostDialog.ask() == HostAsk.Add;
		press("Escape");
		assert v.hostDialog.ask() == HostAsk.Closed,
			"Escape closes the stock add-host dialog";
		assert views.popups().length == 2;
		v.confirm.ask({ what: Closing.Window, program: "vim", count: 1 }, 8, 900);
		layout();
		assert v.confirm.visible();
		press("Escape");
		assert !v.confirm.visible(), "Escape closes stock confirmation";
		assert views.popups().length == 2;
		press("Escape");
		assert views.popups().length == 1 && views.popups()[0].id === "p0";
		v.redraw();
		layout();
		press("Escape");
		assert views.popups().length == 0;
		press("KeyE", "e");
		assert await until((): boolean => seqOf(fake, pane) >= before + 2);
		assert seqOf(fake, pane) == before + 2 && await shows(v, pane, "ze");
		vh.pointerDown(x, y, 1);
		vh.pointerUp(x, y, 1);
		layout();
		assert views.popups().length == 2;
		vh.pointerDown(850.0, 550.0, 1);
		vh.pointerUp(850.0, 550.0, 1);
		layout();
		const left = views.popups();
		assert left.length == 1 && left[0].overlay.kind == "dialog",
			"a press beside a popup closes it";
		vh.pointerDown(850.0, 550.0, 1);
		vh.pointerUp(850.0, 550.0, 1);
		layout();
		assert views.popups().length == 1,
			"a press beside a modal dialog keeps it";
		press("Escape");
		assert views.popups().length == 0, "Escape closes the modal dialog";
		assert errors.length == 0, errors.join("\n");
	} finally {
		dispose();
		views.close();
		await v.detachPanes();
		fake.close();
		cleanUp(path);
	}
}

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
		flush();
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

test "the sidebar opens at the narrowest width that still shows it in full" {
	const notes = new Notes();
	const v = openView(notes);
	try {
		v.connect();
		const h = v.surface();
		registerChromeFont();
		notes.configured({
			outcome: ConfigOutcome.Loaded,
			config: defaults(),
			family: CHROME_FONT_FAMILY,
			error: "",
		});
		const cell = h.metrics.cellWidth();
		assert cell > 0;
		assert h.sidebarCols() == narrowestFullCols(cell),
			`${h.sidebarCols()} cells of ${cell}`;
	} finally {
		await v.quit();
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
