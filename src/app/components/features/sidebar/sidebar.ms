import { Accessor } from "../../../../../../neon/src/core/signal";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { View } from "../../../../../../neon/src/components/primitives";
import { StyleSheet } from "../../../../../../neon/src/api/styleSheet";
import {
	AppCommand,
	CHROME_DIVIDER,
	HaroSurface,
	sidebarRailed,
} from "../../../../surface/surface";
import { AgentsSection, agentRowsOf } from "./agentsSection";
import { sessionRows } from "./rows";
import { SessionsSection } from "./sessionsSection";
import { shownPixels } from "./sidebarEdge";
import { SidebarRail } from "./sidebarRail";

const SIDEBAR_PADDING: float64 = 6;

function SectionDivider(props: { sidebarLeft: Accessor<boolean> }): NeonNode {
	const line = StyleSheet.hairlineWidth;
	return <View style={{ height: line, marginTop: 6, marginBottom: 8 - line,
		marginLeft: props.sidebarLeft() ? -SIDEBAR_PADDING : 0,
		marginRight: props.sidebarLeft() ? 0 : -SIDEBAR_PADDING,
		flexShrink: 0, backgroundColor: CHROME_DIVIDER }} />;
}

export function Sidebar(props: {
	haro: HaroSurface;
	section?: "sessions" | "agents";
	slot?: (name: string, shipped: () => NeonNode) => NeonNode;
}): NeonNode {
	const h = props.haro;
	const agents = agentRowsOf(h);
	if (props.section == "sessions") { return <SessionsSection haro={h} />; }
	if (props.section == "agents") { return <AgentsSection haro={h} />; }
	const part = (name: string, shipped: () => NeonNode): NeonNode =>
		props.slot?.(name, shipped) ?? shipped();
	const railed = (): boolean =>
		sidebarRailed(h.sidebarCols(), h.metrics.cellWidth());
	return <View style={{
		flexDirection: "column", flexGrow: 0, flexShrink: 0,
		flexBasis: shownPixels(h), width: shownPixels(h), minHeight: 0,
		overflow: "hidden", paddingTop: 2,
		paddingLeft: h.sidebarLeft() ? SIDEBAR_PADDING : 0,
		paddingRight: h.sidebarLeft() ? 0 : SIDEBAR_PADDING,
		backgroundColor: h.theme().background,
	}}>
		<Show when={!railed()} fallback={
			<SidebarRail sessions={sessionRows(h.hosts())} agents={agents()}
				background={h.theme().background}
				run={(command: AppCommand): void => { h.run(command); }} />}>
			{part("sessions", (): NeonNode =>
				<SessionsSection haro={h} maxHeight="45%" />)}
			<SectionDivider sidebarLeft={h.sidebarLeft()} />
			{part("agents", (): NeonNode => <AgentsSection haro={h} />)}
		</Show>
	</View>;
}
