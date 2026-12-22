import { Accessor } from "../../../../../../neon/src/core/signal";
import {
	ForKeyedBy,
	Show,
} from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	ScrollView,
	View,
} from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon,
	AgentStatus,
	AppCommand,
	CHROME_BORDER,
	CHROME_SELECTED,
} from "../../../../surface/surface";
import { RowKind, RowOf, RowRole, SidebarRow, pressCommand } from "./rows";
import { ROW_HEIGHT } from "./sectionParts";
import { SessionAvatar } from "./sessionsSection";

function RailRow(props: {
	row: RowOf;
	background: Accessor<string>;
	run: (command: AppCommand) => void;
}): NeonNode {
	const pressed = (e: NeonEvent): void => {
		const command = props.row().pressCommand();
		if (e.button == 1 && command !== null) { props.run(command); }
	};
	const marked = (): boolean => props.row().kind == RowKind.Session ||
		props.row().kind == RowKind.Agent;
	return <Show when={marked()}>
		<View style={{
			flexDirection: "row", height: ROW_HEIGHT + 2, marginBottom: 1,
			alignItems: "center", justifyContent: "center", flexShrink: 0,
			borderRadius: 6,
			backgroundColor: props.row().role == RowRole.Selected
				? CHROME_SELECTED : props.background(),
		}} onPointerDown={pressed}>
			<Show when={props.row().kind == RowKind.Agent}
				fallback={<SessionAvatar row={props.row} />}>
				<AgentIcon app={props.row().app} small={false} />
				<AgentStatus state={props.row().state} showLabel={false} />
			</Show>
		</View>
	</Show>;
}

export function SidebarRail(props: {
	sessions: Accessor<SidebarRow[]>;
	agents: Accessor<SidebarRow[]>;
	background: Accessor<string>;
	run: (command: AppCommand) => void;
}): NeonNode {
	const mark = (row: RowOf, index: Accessor<number>): NeonNode =>
		<RailRow row={row} background={props.background} run={props.run} />;
	const key = (r: SidebarRow): string => r.key;
	return <ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<ForKeyedBy each={props.sessions()} keyed={key} usesIndex={false}>
			{mark}
		</ForKeyedBy>
		<Show when={props.agents().length > 0}>
			<View style={{ height: 1, marginTop: 7, marginBottom: 8,
				marginLeft: 6, marginRight: 6, flexShrink: 0,
				backgroundColor: CHROME_BORDER }} />
		</Show>
		<ForKeyedBy each={props.agents()} keyed={key} usesIndex={false}>
			{mark}
		</ForKeyedBy>
	</ScrollView>;
}
