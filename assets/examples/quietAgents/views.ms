import {
	Accessor, ForKeyedBy, HaroViews, NeonEvent, NeonNode, ScrollView, Show, View, ViewProps,
} from "haro/views";
import {
	AGENT_ROW_HEIGHT, AgentIcon, AgentStatus, CAPTION_SIZE, CHROME_ALERT, CHROME_FOREGROUND, CHROME_MUTED,
	CHROME_SELECTED, ChromeCaption, ChromeText, INSET, IconColumn, RowKind, RowRole, SectionLabel, SidebarRow,
	TEXT_SIZE, agentRowsOf,
} from "haro/sidebar";
import { AppCommandKind, HostId, PaneId, SidebarHost } from "haro/surface";

function Agents(props: ViewProps): NeonNode {
	const h = props.haro;
	const well = (): string => h.theme().background;
	const agents = agentRowsOf(h);
	const pressed = (r: SidebarRow, e: NeonEvent): void => {
		if (e.button != 1 || r.kind != RowKind.Agent) { return; }
		h.run({ kind: AppCommandKind.FocusPane, pane: { host: r.host as HostId, pane: r.id as PaneId } });
	};
	const groupRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{ height: 22, marginTop: 6, paddingLeft: INSET, flexShrink: 0,
			justifyContent: "center" }}>
			<ChromeCaption size={CAPTION_SIZE} text={item().text} color={CHROME_MUTED} />
		</View>;
	const agentRow = (item: Accessor<SidebarRow>): NeonNode =>
		<View style={{
			flexDirection: "row", height: AGENT_ROW_HEIGHT, marginBottom: 1,
			alignItems: "center", flexShrink: 0,
			paddingLeft: INSET, paddingRight: 6, borderRadius: 8,
			backgroundColor: item().role == RowRole.Selected
				? CHROME_SELECTED : well(),
		}} onPointerDown={(e: NeonEvent): void => { pressed(item(), e); }}>
			<IconColumn><AgentIcon app={item().app} small={false} /></IconColumn>
			<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
				<ChromeText size={TEXT_SIZE} text={item().text}
					color={item().role == RowRole.Dim ? CHROME_MUTED : CHROME_FOREGROUND} />
			</View>
			<Show when={item().detail != ""}>
				<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6 }}>
					<ChromeCaption size={CAPTION_SIZE} text={item().detail}
						color={CHROME_MUTED} />
				</View>
			</Show>
			<View style={{ marginLeft: 6 }}>
				<AgentStatus state={item().state} showLabel={true} />
			</View>
		</View>;
	const agentEntry = (item: Accessor<SidebarRow>, index: Accessor<number>): NeonNode =>
		<Show when={item().kind == RowKind.Group} fallback={agentRow(item)}>
			{groupRow(item)}
		</Show>;
	return <View style={{ flexDirection: "column",
		flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<SectionLabel text="Agents" />
		<ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
			<ForKeyedBy each={agents()}
				keyed={(r: SidebarRow): string => r.key} usesIndex={false}>
				{agentEntry}
			</ForKeyedBy>
			<View style={{ paddingLeft: INSET, flexShrink: 0 }}>
				<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED} text={
					agents().length == 0 ? "No reported agents" : ""} />
				<ChromeCaption size={CAPTION_SIZE} color={CHROME_ALERT} text={h.hosts()
					.map((host: SidebarHost): string => host.metadataError)
					.filter((s: string): boolean => s != "").join(" · ")} />
			</View>
		</ScrollView>
	</View>;
}

export const views: HaroViews = { agents: Agents };
