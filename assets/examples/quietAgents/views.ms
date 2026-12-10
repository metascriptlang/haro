import { HaroViews, NeonNode, View, ViewProps } from "haro/views";
import {
	AgentAppIcon, AgentDetail, AgentList, AgentName, AgentRowFrame, AgentState, RowOf, SectionLabel,
} from "haro/sidebar";

function Agents(props: ViewProps): NeonNode {
	return <View style={{ flexDirection: "column", flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<SectionLabel text="Agents" />
		<AgentList haro={props.haro}>
			{(row: RowOf): NeonNode => <AgentRowFrame haro={props.haro} row={row}>
				<AgentAppIcon row={row} />
				<AgentName row={row} />
				<AgentDetail row={row} />
				<AgentState row={row} />
			</AgentRowFrame>}
		</AgentList>
	</View>;
}

export const views: HaroViews = { agents: Agents };
