import { NeonNode } from "../../../neon/src/render/node";
import { NeonEvent } from "../../../neon/src/render/event";
import { For, Show } from "../../../neon/src/macros/ui/flow";
import { Accessor } from "../../../neon/src/core/signal";
import { createEffect } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import { PixelRatio } from "../../../neon/src/api/pixelRatio";
import { View, Void } from "../../../neon/src/components/primitives";
import { Placed } from "../workspace/tree";
import { HostId, HostPane } from "../workspace/hosted";
import { Notice } from "./components/features/notice/notice";
import { PasteDialog } from "./components/features/paste/pasteDialog";
import { cancelDialog, confirmDialog } from "./components/features/terminal/paneEvents";
import { TerminalPane } from "./components/features/terminal/terminalPane";
import { PaneFrame } from "./components/features/workspace/paneFrame";
import { Sidebar } from "./components/features/sidebar/sidebar";
import { ConfirmClose } from "./components/features/confirm/confirmClose";
import { HostDialog } from "./components/features/hosts/hostDialog";
import { CursorTrail } from "./components/content/cursor";
import {
	WorkspaceView,
	begin,
	connect,
	laidOut,
	paneAt,
	relayout,
	surface,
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
		<TerminalPane model={m} focused={v.layout().focused == id} />
		<CursorTrail model={m.cursor} />
		<PasteDialog
			model={m.dialog}
			metrics={m.metrics}
			onConfirm={(): void => { m.confirmDialog(); }}
			onCancel={(): void => { m.cancelDialog(); }}
		/>
		<Notice haro={v.surface()} pane={props.at} />
	</View>;
}

function SidebarOf(props: { view: WorkspaceView }): NeonNode {
	const v = props.view;
	return <Sidebar haro={v.surface()} />;
}

function HostFrame(props: { view: WorkspaceView }): NeonNode {
	const v = props.view;
	return <PaneFrame haro={v.surface()}
		pane={(at: HostPane): NeonNode => <PaneView view={v} at={at} />}
	/>;
}

export function App(v: WorkspaceView): NeonNode {
	v.connect();
	createEffect(
		(): number => PixelRatio.get(),
		(ratio: number, was: number | null): Cleanup | null => {
			if (was !== null) { v.relayout(); }
			return null;
		},
	);
	v.begin();
	return <Void style={{ backgroundColor: v.chrome().background }}>
		<View style={{ flexGrow: 1, flexDirection: "row" }}>
			<Show when={v.sidebarShown() && v.chrome().sidebarLeft}>
				<SidebarOf view={v} />
			</Show>
			<View
				style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
				onLayout={(e: NeonEvent): void => { v.laidOut(e); }}>
				<For each={[v.shown()]} keyed={(h: HostId): number => h as int32}>
					{(shown: Accessor<HostId>): NeonNode => <HostFrame view={v} />}
				</For>
			</View>
			<Show when={v.sidebarShown() && !v.chrome().sidebarLeft}>
				<SidebarOf view={v} />
			</Show>
		</View>
		<HostDialog haro={v.surface()} />
		<ConfirmClose haro={v.surface()} />
	</Void>;
}
