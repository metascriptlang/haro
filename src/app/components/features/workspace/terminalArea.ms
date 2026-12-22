import { Accessor } from "../../../../../../neon/src/core/signal";
import { For } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import { HaroSurface, HostId, HostPane } from "../../../../surface/surface";
import { Placed } from "../../../../workspace/tree";
import { RunningPane } from "../../../panes";
import { UserViews } from "../../../views/userViews";
import {
	WorkspaceView, laidOut, paneAt, paneOwnsKeyboard,
} from "../../../workspaceView";
import { paneHeaderSlot } from "./guestSlots";
import { PaneFrame } from "./paneFrame";
import { paneHeaderHeight } from "./paneGeometry";
import { show } from "./paneMenuModel";
import { PaneCursors, PaneView } from "./paneView";

function HostPanes(props: {
	view: WorkspaceView;
	haro: HaroSurface;
	views: UserViews | null;
}): NeonNode {
	const v = props.view;
	const h = props.haro;
	const running = (at: HostPane): RunningPane | null => v.paneAt(at);
	const openMenu = (at: HostPane, x: number, y: number): void => {
		v.paneMenu.show({ at, x, y, active: h.frame().layout.focused });
	};
	return <PaneFrame haro={h} contextMenu={openMenu}
		remainderAtLeft={(): boolean => !h.sidebarShown() || h.sidebarLeft()}
		header={paneHeaderSlot(props.views)}
		pane={(at: HostPane): NeonNode => <PaneView haro={h} at={at}
			running={running}
			placed={v.layout().panes.some((p: Placed): boolean =>
				p.pane.id == at.pane)}
			focused={v.layout().focused == at.pane && v.paneOwnsKeyboard()} />}
	/>;
}

export function TerminalArea(props: {
	view: WorkspaceView;
	haro: HaroSurface;
	views: UserViews | null;
}): NeonNode {
	const v = props.view;
	const h = props.haro;
	const placed = (): HostPane[] => v.layout().panes
		.map((p: Placed): HostPane => ({ host: v.shown(), pane: p.pane.id }));
	return <View style={{ flexGrow: 1, flexShrink: 1,
		flexBasis: 0, flexDirection: "column" }}>
		<View style={{ flexShrink: 0,
			height: paneHeaderHeight(h.frame(), h.metrics) }} />
		<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
			onLayout={(e: NeonEvent): void => { v.laidOut(e); }}>
			<For each={[v.shown()]} keyed={(id: HostId): number => id as int32}>
				{(shown: Accessor<HostId>): NeonNode =>
					<HostPanes view={v} haro={h} views={props.views} />}
			</For>
			<PaneCursors panes={placed()}
				running={(at: HostPane): RunningPane | null => v.paneAt(at)} />
		</View>
	</View>;
}
