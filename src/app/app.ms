import { NeonNode } from "../../../neon/src/render/node";
import { Host, HostNode } from "../../../neon/src/render/host";
import { onCleanup } from "../../../neon/src/core/cleanup";
import { FrameShot, ShotDone, captureWindow, notDrawnYet } from "./shot";
import { NeonEvent } from "../../../neon/src/render/event";
import { ForUnkeyed } from "../../../neon/src/macros/ui/flow";
import { Accessor } from "../../../neon/src/core/signal";
import { createEffect } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { PixelRatio } from "../../../neon/src/api/pixelRatio";
import { View, Void } from "../../../neon/src/components/primitives";
import { HostPane } from "../workspace/hosted";
import { HaroLayout, tweakedLayout } from "../surface/viewLayout";
import { AgentFinder } from "./components/features/agents/agentFinder";
import { ConfirmClose } from "./components/features/confirm/confirmClose";
import { HostDialog } from "./components/features/hosts/hostDialog";
import {
	DefaultLayout,
} from "./components/features/workspace/defaultLayout";
import {
	terminalMenuSlot,
} from "./components/features/workspace/guestSlots";
import { LayoutBlock } from "./components/features/workspace/layoutBlock";
import { PaneMenu } from "./components/features/workspace/paneMenu";
import { TerminalArea } from "./components/features/workspace/terminalArea";
import { GuestPopups } from "./components/layout/guestPopups";
import { ToastStack } from "./components/layout/toastStack";
import { LayoutView } from "./components/layout/viewLayout";
import {
	UserViews,
	linkClickOf,
	notify,
	openLink,
	watch,
} from "./views/userViews";
import {
	AppHooks,
	WorkspaceView,
	begin,
	builtInOwnsKeyboard,
	connect,
	dismissPaneMenu,
	giveKeyboardToPane,
	relayout,
	surface,
} from "./workspaceView";

interface DrawnWindow {
	shot: FrameShot;
}

function guestHooks(v: WorkspaceView, views: UserViews): AppHooks {
	const stock = v.app;
	views.stockNotify = v.host.notify;
	return {
		...stock,
		popupOpen: (): boolean => views.popups().length > 0,
		layoutRoot: (): HaroLayout | null => views.layout(),
		sidebarTakesSpare: (): boolean =>
			views.layout() === null && !views.names().includes("sidebar"),
		notify: (title: string, body: string, silent: boolean): void =>
			views.notify(title, body, silent),
		openLink: (uri: string, at: HostPane): void => {
			views.openLink(linkClickOf(uri, at), (): void => {
				stock.openLink(uri, at);
			});
		},
	};
}

function stockHooks(v: WorkspaceView): AppHooks {
	return { ...v.app, sidebarTakesSpare: (): boolean => true };
}

function relayoutOnScaleChange(v: WorkspaceView): void {
	createEffect(
		(): number => PixelRatio.get(),
		(ratio: number, was: number | null): Cleanup | null => {
			if (was !== null) { v.relayout(); }
			return null;
		},
	);
}

function returnKeyboardWhenMenuCloses(v: WorkspaceView): void {
	createEffect(
		(): boolean => v.paneMenu.visible(),
		(open: boolean, was: boolean | null): Cleanup | null => {
			if (!open && was === true) { v.giveKeyboardToPane(); }
			return null;
		},
	);
}

function windowShot(drawn: DrawnWindow): NeonNode {
	return (host: Host, parent: HostNode, before: HostNode | null): void => {
		drawn.shot = captureWindow(host, parent);
		onCleanup((): void => { drawn.shot = notDrawnYet; });
	};
}

export function App(
	v: WorkspaceView,
	views: UserViews | null = null,
): NeonNode {
	const h = v.surface();
	const drawn: DrawnWindow = { shot: notDrawnYet };
	const hooks = views === null ? stockHooks(v) : guestHooks(v, views);
	if (views !== null) { views.watch(h); }
	v.connect({
		...hooks,
		shot: (done: ShotDone): void => { drawn.shot(done); },
	});
	relayoutOnScaleChange(v);
	v.begin();
	returnKeyboardWhenMenuCloses(v);

	const guestLayouts = (): HaroLayout[] => {
		const root = views?.layout();
		return root === null ? [] : [tweakedLayout(root, v.layoutTweaks.all())];
	};
	const terminals = (): NeonNode =>
		<TerminalArea view={v} haro={h} views={views} />;
	const block = (name: string, input: string): NeonNode =>
		<LayoutBlock haro={h} views={views} name={name} input={input}
			terminals={terminals} />;
	const restoreKeyboard = (): void => { v.giveKeyboardToPane(); };
	const toasts: NeonNode | null =
		views === null ? null : <ToastStack views={views} />;
	const popups: NeonNode | null = views === null ? null
		: <GuestPopups views={views} active={!v.builtInOwnsKeyboard()}
			restore={restoreKeyboard} />;
	const guestMenu = views === null ? null : terminalMenuSlot(views);
	return <Void style={{ backgroundColor: h.theme().background,
		flexDirection: "column" }}>
		<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0,
			flexDirection: "column" }}
			onPointerDown={(e: NeonEvent): void => {
				if (views !== null) { views.pointer = { x: e.x, y: e.y }; }
			}}
			onPointerUp={(e: NeonEvent): void => { restoreKeyboard(); }}>
			{windowShot(drawn)}
			<ForUnkeyed each={guestLayouts()} fallback={
				<DefaultLayout haro={h} views={views} terminals={terminals} />}>
				{(root: Accessor<HaroLayout>): NeonNode =>
					<LayoutView node={root()} block={block} theme={h.theme} />}
			</ForUnkeyed>
			{toasts}
			{popups}
			<PaneMenu haro={h} menu={v.paneMenu.target}
				dismiss={(): void => { v.dismissPaneMenu(); }}
				custom={views?.names().includes("terminalMenu")
					? guestMenu : null} />
			<AgentFinder haro={h} />
			<HostDialog haro={h} />
			<ConfirmClose haro={h} />
		</View>
	</Void>;
}
