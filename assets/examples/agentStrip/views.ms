import {
	HaroViews, NeonEvent, NeonNode, Pressable, Text, View, ViewProps,
} from "haro/views";
import {
	AppCommandKind, HaroSurface, HostPane, SidebarAgent,
} from "haro/surface";

struct Entry {
	at: HostPane;
	agent: SidebarAgent;
}

function entries(h: HaroSurface): Entry[] {
	const result: Entry[] = [];
	for (const host of h.hosts()) {
		if (!host.live) { continue; }
		for (const agent of host.agents) {
			result.push({ at: { host: host.id as HostPane["host"],
				pane: agent.pane as HostPane["pane"] }, agent: agent });
		}
	}
	return result;
}

function AgentStrip(props: ViewProps): NeonNode {
	const h = props.haro;
	const current = (): Entry | null => entries(h).find(x => x.agent.focused);
	const title = (): string => {
		const row = current();
		return row === null ? "No focused agent" : row.agent.title;
	};
	const next = (event: NeonEvent): void => {
		const rows = entries(h);
		if (rows.length == 0) { return; }
		const i = rows.findIndex(x => x.agent.focused);
		h.run({ kind: AppCommandKind.FocusPane, pane: rows[(i + 1) % rows.length].at });
	};
	return <View style={{ height: 28, flexDirection: "row", alignItems: "center",
		paddingHorizontal: 10, gap: 8, backgroundColor: h.theme().background }}>
		<Pressable onPress={next} style={{ paddingHorizontal: 8, borderRadius: 4,
			borderWidth: 1, borderColor: h.theme().accent }}>
			<Text style={{ fontSize: 12, color: h.theme().accent }}>
				{`Agents (${entries(h).length})  ›`}
			</Text>
		</Pressable>
		<Text numberOfLines={1} ellipsizeMode="tail" style={{ flexShrink: 1,
			fontSize: 13, color: h.theme().foreground }}>{title()}</Text>
	</View>;
}

export const views: HaroViews = { statusBar: AgentStrip };
