import { NeonNode } from "../../../neon/src/render/node";
import { Host, HostNode } from "../../../neon/src/render/host";
import { onCleanup } from "../../../neon/src/core/cleanup";
import { captureWindow, notDrawnYet } from "./shot";
import { NeonEvent } from "../../../neon/src/render/event";
import { Style } from "../../../neon/src/render/style";
import { For, ForUnkeyed, Show } from "../../../neon/src/macros/ui/flow";
import { Accessor, untrack } from "../../../neon/src/core/signal";
import { createEffect, onSettled } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { PixelRatio } from "../../../neon/src/api/pixelRatio";
import { View, Void } from "../../../neon/src/components/primitives";
import { Placed } from "../workspace/tree";
import { HostId, HostPane } from "../workspace/hosted";
import { Notice } from "./components/features/notice/notice";
import { PasteDialog } from "./components/features/paste/pasteDialog";
import { cancelDialog, confirmDialog } from "./components/features/terminal/paneEvents";
import { TerminalPane } from "./components/features/terminal/terminalPane";
import { PaneMenu, PaneMenuTarget } from "./components/features/workspace/paneMenu";
import { TerminalMenuProps } from "../surface/frame";
import { ToastProps } from "../surface/dialog";
import {
	PANE_MARGIN, PaneFrame, paneGutter, paneHeaderHeight,
} from "./components/features/workspace/paneFrame";
import { paneHeaderAdapter } from "./components/features/workspace/paneHeaderSlot";
import { StatusBar } from "./components/features/workspace/statusBar";
import { TabBar } from "./components/features/workspace/tabBar";
import { Brand, TopBar } from "./components/features/workspace/topBar";
import {
	GuestPopupEntry, Overridable, PopupSlot, UserViews, dismissPopup, dismissToast, linkClickOf, notify, openLink,
} from "./userViews";
import { PopupStack } from "./components/layout/popupStack";
import { GuestOverlay } from "./components/layout/guestOverlay";
import { Sidebar, SidebarDrag, SidebarEdge } from "./components/features/sidebar/sidebar";
import { ConfirmClose } from "./components/features/confirm/confirmClose";
import { HostDialog } from "./components/features/hosts/hostDialog";
import { GridNavigation } from "./components/layout/gridNavigation";
import { AgentFinder } from "./components/features/agents/agentFinder";
import { LayoutView } from "./components/layout/viewLayout";
import { HaroLayout, tweakedLayout } from "../surface/viewLayout";
import { CursorTrail } from "./components/content/cursor";
import {
	WorkspaceView,
	begin,
	builtInOwnsKeyboard,
	connect,
	dismissPaneMenu,
	giveKeyboardToPane,
	laidOut,
	paneAt,
	paneOwnsKeyboard,
	relayout,
	surface,
	swapPane,
} from "./workspaceView";

function PaneView(props: { view: WorkspaceView; at: HostPane }): NeonNode {
	const v = props.view;
	const id = props.at.pane;
	const laidOutAndRunning = (): boolean =>
		v.layout().panes.some((p: Placed): boolean => p.pane.id == id) && v.paneAt(props.at) !== null;
	return <View style={{ flexGrow: 1 }}>
		<Show when={laidOutAndRunning()}>
			<RunningPaneView view={v} at={props.at} />
		</Show>
	</View>;
}

function RunningPaneView(props: { view: WorkspaceView; at: HostPane }): NeonNode {
	const v = props.view;
	const id = props.at.pane;
	const running = v.paneAt(props.at);
	if (running === null) { throw new Error(`internal: pane ${id as int32} is shown before it runs`); }
	const m = running.model;
	return <View style={{ flexGrow: 1 }}>
		<TerminalPane model={m} focused={v.layout().focused == id && v.paneOwnsKeyboard()} />
		<PasteDialog
			model={m.dialog}
			metrics={m.metrics}
			onConfirm={(): void => { m.confirmDialog(); }}
			onCancel={(): void => { m.cancelDialog(); }}
		/>
		<Notice haro={v.surface()} pane={props.at} />
	</View>;
}

function PaneCursor(props: { view: WorkspaceView; at: HostPane }): NeonNode {
	const running = props.view.paneAt(props.at);
	if (running === null) { throw new Error(`internal: pane ${props.at.pane as int32} draws a cursor before it runs`); }
	return <CursorTrail model={running.model.cursor} />;
}

// Every pane's cursor trail draws in one layer after all the panes, so a cursor travelling to another
// pane stays above the panes it crosses.
function PaneCursors(props: { view: WorkspaceView }): NeonNode {
	const v = props.view;
	const running = (): HostPane[] => v.layout().panes
		.map((p: Placed): HostPane => ({ host: v.shown(), pane: p.pane.id }))
		.filter((at: HostPane): boolean => v.paneAt(at) !== null);
	return <For each={running()} keyed={(at: HostPane): string => `${at.host as int32}:${at.pane as int32}`}>
		{(at: Accessor<HostPane>): NeonNode => <PaneCursor view={v} at={at()} />}
	</For>;
}

const BAR_BOX: Style = { flexDirection: "column", flexShrink: 0 };

function SidebarOf(props: { view: WorkspaceView; views: UserViews | null }): NeonNode {
	const v = props.view;
	const views = props.views;
	const part = (name: string, shipped: () => NeonNode): NeonNode =>
		<Overridable views={views} name={name} fallback={shipped}
			box={{ flexDirection: "column", flexGrow: name == "agents" ? 1 : 0, flexShrink: 1, minHeight: 0 }} />;
	return <Overridable views={views} name="sidebar" box={{ flexDirection: "column", flexShrink: 0 }}
		fallback={(): NeonNode => <Sidebar haro={v.surface()} slot={part} />} />;
}

function HostFrame(props: { view: WorkspaceView; menu: (at: HostPane, x: number, y: number) => void; views?: UserViews | null }): NeonNode {
	const v = props.view;
	const uv = props.views ?? null;
	return <PaneFrame haro={v.surface()} contextMenu={props.menu}
		remainderAtLeft={(): boolean => !v.sidebarShown() || v.chrome().sidebarLeft}
		header={paneHeaderAdapter(uv)}
		pane={(at: HostPane): NeonNode => <PaneView view={v} at={at} />}
	/>;
}

const TOAST_DISPLAY_MS: int32 = 5000;
const TOAST_BOX: Style = { width: 340, maxWidth: "100%", flexDirection: "column",
	flexShrink: 0, pointerEvents: "box-none" };

function ToastSlot(props: { views: UserViews; toast: ToastProps }): NeonNode {
	const views = props.views;
	const toast = props.toast;
	onSettled((): Cleanup | null => {
		const timer = setTimeout((): void => { views.dismissToast(toast.id); }, TOAST_DISPLAY_MS);
		return (): void => { clearTimeout(timer); };
	});
	return <Overridable views={views} name="toast" input={JSON.stringify(toast)}
		box={TOAST_BOX} fallback={(): NeonNode => <View />} />;
}

function toastsOf(views: UserViews | null): NeonNode | null {
	if (views === null) { return null; }
	const guest: UserViews = views;
	return <View style={{ position: "absolute", bottom: 16, right: 16, left: 16,
		flexDirection: "column", gap: 8, alignItems: "flex-end", pointerEvents: "box-none" }}>
		<For each={guest.toasts()} keyed={(toast: ToastProps): string => toast.id}>
			{(toast: Accessor<ToastProps>): NeonNode =>
				<ToastSlot views={guest} toast={untrack((): ToastProps => toast())} />}
		</For>
	</View>;
}

export function App(v: WorkspaceView, views: UserViews | null = null): NeonNode {
	const h = v.surface();
	const popups = (): GuestPopupEntry[] => views?.popups() ?? [];
	v.guestPopupOpen = (): boolean => popups().length > 0;
	if (views !== null) {
		const guest = views;
		guest.stockNotify = v.host.notify;
		v.notify = (title: string, body: string): void => guest.notify(title, body);
		const stockOpen = v.openLink;
		v.openLink = (uri: string, at: HostPane): void => {
			guest.openLink(linkClickOf(uri, at), (): void => { stockOpen(uri, at); });
		};
	}
	views?.watch(h);
	v.connect();
	createEffect(
		(): number => PixelRatio.get(),
		(ratio: number, was: number | null): Cleanup | null => {
			if (was !== null) { v.relayout(); }
			return null;
		},
	);
	v.begin();
	const openMenu = (at: HostPane, x: number, y: number): void => {
		v.setPaneMenu({ at: at, x: x, y: y, active: h.frame().layout.focused });
	};
	createEffect(
		(): boolean => v.paneMenu() !== null,
		(open: boolean, was: boolean | null): Cleanup | null => {
			if (!open && was === true) { v.giveKeyboardToPane(); }
			return null;
		},
	);
	const customMenu = (target: PaneMenuTarget, stock: () => NeonNode): NeonNode => {
		const input: TerminalMenuProps = { at: target.at, active: target.active };
		return <Overridable views={views} name="terminalMenu" input={JSON.stringify(input)}
			box={{ flexDirection: "column" }} fallback={stock} />;
	};
	const drag: SidebarDrag = { held: false, from: 0, width: 0 };
	const terminals = (): NeonNode => <View style={{ flexGrow: 1, flexShrink: 1,
		flexBasis: 0, flexDirection: "column" }}>
		<View style={{ flexShrink: 0, height: paneHeaderHeight(h.frame(), h.metrics) }} />
		<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
			onLayout={(e: NeonEvent): void => { v.laidOut(e); }}>
			<For each={[v.shown()]} keyed={(id: HostId): number => id as int32}>
				{(shown: Accessor<HostId>): NeonNode => <HostFrame view={v} menu={openMenu} views={views} />}
			</For>
			<PaneCursors view={v} />
		</View>
	</View>;
	const brand = (): NeonNode => <Overridable views={views} name="brand"
		fallback={(): NeonNode => <Brand />} />;
	const topBar = (): NeonNode => <Overridable views={views} name="topBar" box={BAR_BOX}
		fallback={(): NeonNode => <TopBar haro={h}
			leftSidebar={(): boolean => v.chrome().sidebarLeft} brand={brand} />} />;
	const defaultGrid = (): NeonNode => <GridNavigation rowHeight={h.metrics.rowHeight} paneInset={(): float64 => h.frame().inset}
				reserved={paneHeaderHeight(h.frame(), h.metrics) + 2 * h.frame().inset}
				bar={topBar}
				body={(): NeonNode => <View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0,
				flexDirection: "row" }}
				onPointerMove={(e: NeonEvent): void => { drag.dragged(h, v.chrome().sidebarLeft, e); }}
				onPointerUp={(e: NeonEvent): void => { drag.held = false; }}>
				<Show when={v.sidebarShown() && v.chrome().sidebarLeft}>
					<SidebarOf view={v} views={views} />
				</Show>
				<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0,
					flexDirection: "column",
					marginLeft: v.sidebarShown() && v.chrome().sidebarLeft ? paneGutter(h) : PANE_MARGIN,
					marginRight: paneGutter(h) }}>
					{terminals()}
				</View>
				<Show when={v.sidebarShown() && !v.chrome().sidebarLeft}>
					<SidebarOf view={v} views={views} />
				</Show>
				<Show when={v.sidebarShown()}>
					<SidebarEdge haro={h} left={v.chrome().sidebarLeft} drag={drag} />
				</Show>
			</View>} />;
	const status = (): NeonNode => <Overridable views={views} name="statusBar" box={BAR_BOX}
		fallback={(): NeonNode => <StatusBar haro={h} />} />;
	const defaults = (): NeonNode => <View style={{ flexGrow: 1, flexDirection: "column" }}>
		{defaultGrid()}{status()}
	</View>;
	const builtIn = (name: string): NeonNode => match (name) {
		"brand" => <Brand />,
		"tabs" => <TabBar haro={h} />,
		"topBar" => <TopBar haro={h} brand={brand} />,
		"sidebar" => <Sidebar haro={h} />,
		"sessions" => <Sidebar haro={h} section="sessions" />,
		"agents" => <Sidebar haro={h} section="agents" />,
		"terminals" => terminals(),
		"status" => <StatusBar haro={h} />,
		"statusBar" => <StatusBar haro={h} />,
		_ => <View />,
	};
	const block = (name: string, input: string): NeonNode => <Overridable views={views} name={name} input={input}
		box={{ flexGrow: 1, flexDirection: "column" }} fallback={(): NeonNode => builtIn(name)} />;
	v.layoutRoot = (): HaroLayout | null => views?.layout() ?? null;
	v.sidebarTakesSpare = (): boolean => views === null || (views.layout() === null && !views.names().includes("sidebar"));
	const roots = (): HaroLayout[] => {
		const root = views?.layout();
		return root === null ? [] : [tweakedLayout(root, v.layoutTweaks())];
	};
	const shotRoot: NeonNode = (host: Host, parent: HostNode, before: HostNode | null): void => {
		v.shot = captureWindow(host, parent);
		onCleanup((): void => { v.shot = notDrawnYet; });
	};
	return <Void style={{ backgroundColor: h.theme().background, flexDirection: "column" }}>
		<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0, flexDirection: "column" }}
			onPointerDown={(e: NeonEvent): void => { if (views !== null) { views.pointer = { x: e.x, y: e.y }; } }}
			onPointerUp={(e: NeonEvent): void => { v.giveKeyboardToPane(); }}>
			{shotRoot}
			<ForUnkeyed each={roots()} fallback={defaults()}>
				{(root: Accessor<HaroLayout>): NeonNode =>
					<LayoutView node={root()} block={block} theme={h.theme} />}
			</ForUnkeyed>
			{toastsOf(views)}
			<PopupStack entries={popups()} active={!v.builtInOwnsKeyboard()}
				dismiss={(id: string): void => { views?.dismissPopup(id); }}
				restore={(): void => { v.giveKeyboardToPane(); }}>
				{(popup: Accessor<GuestPopupEntry>): NeonNode => {
					const entry = untrack((): GuestPopupEntry => popup());
					return <GuestOverlay overlay={entry.overlay} dismiss={(): void => { views?.dismissPopup(entry.id); }}>
						<PopupSlot views={views} id={entry.id} name={entry.overlay.view}
							input={entry.overlay.input} fallback={(): NeonNode => <View />} />
					</GuestOverlay>;
				}}
			</PopupStack>
			<PaneMenu haro={h} menu={v.paneMenu} dismiss={(): void => { v.dismissPaneMenu(); }}
				custom={views?.names().includes("terminalMenu") ? customMenu : null} />
			<AgentFinder haro={v.surface()} />
			<HostDialog haro={v.surface()} />
			<ConfirmClose haro={v.surface()} />
		</View>
	</Void>;
}
