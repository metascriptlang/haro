import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import { HaroSurface } from "../../../../surface/surface";
import { UserViews } from "../../../views/userViews";
import { GridNavigation } from "../../layout/gridNavigation";
import {
	SidebarDrag,
	SidebarEdge,
	dragged,
} from "../sidebar/sidebarEdge";
import { SidebarSlot, StatusBarSlot, TopBarSlot } from "./guestSlots";
import { PANE_MARGIN, paneGutter, paneHeaderHeight } from "./paneGeometry";
import { WindowButtons } from "./windowButtons";

function SidebarBeside(props: {
	haro: HaroSurface;
	views: UserViews | null;
	terminals: () => NeonNode;
}): NeonNode {
	const h = props.haro;
	const drag: SidebarDrag = { held: false, from: 0, width: 0 };
	return <View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0,
		flexDirection: "row" }}
		onPointerMove={(e: NeonEvent): void => {
			drag.dragged(h, h.sidebarLeft(), e);
		}}
		onPointerUp={(e: NeonEvent): void => { drag.held = false; }}>
		<Show when={h.sidebarShown() && h.sidebarLeft()}>
			<SidebarSlot haro={h} views={props.views} />
		</Show>
		<View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0,
			flexDirection: "column",
			marginLeft: h.sidebarShown() && h.sidebarLeft()
				? paneGutter(h) : PANE_MARGIN,
			marginRight: paneGutter(h) }}>
			{props.terminals()}
		</View>
		<Show when={h.sidebarShown() && !h.sidebarLeft()}>
			<SidebarSlot haro={h} views={props.views} />
		</Show>
		<Show when={h.sidebarShown()}>
			<SidebarEdge haro={h} left={h.sidebarLeft} drag={drag} />
		</Show>
	</View>;
}

export function DefaultLayout(props: {
	haro: HaroSurface;
	views: UserViews | null;
	terminals: () => NeonNode;
}): NeonNode {
	const h = props.haro;
	const inset = (): float64 => h.frame().inset;
	return <View style={{ flexGrow: 1, flexDirection: "column" }}>
		<GridNavigation rowHeight={h.metrics.rowHeight} paneInset={inset}
			reserved={paneHeaderHeight(h.frame(), h.metrics) + 2 * inset()}
			bar={(): NeonNode => <TopBarSlot haro={h} views={props.views} />}
			corner={(): NeonNode => <WindowButtons haro={h} />}
			body={(): NeonNode => <SidebarBeside haro={h} views={props.views}
				terminals={props.terminals} />} />
		<StatusBarSlot haro={h} views={props.views} />
	</View>;
}
