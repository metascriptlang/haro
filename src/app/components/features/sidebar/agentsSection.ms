import {
	Accessor,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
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
import { AgentIcon, AgentStatus } from "../../ui/marks";
import { ChromeCaption, ChromeText } from "../../ui/chromeText";
import {
	CHROME_ALERT,
	CHROME_FOREGROUND,
	CHROME_MUTED,
	CHROME_SELECTED,
} from "../../../theme";
import { SidebarHost } from "../../../../surface/sidebar";
import { HaroSurface } from "../../../../surface/contract";
import { agesText, duration, readAges, trackAges } from "./agentAges";
import {
	RowKind,
	RowOf,
	RowRole,
	SidebarRow,
	agentRows,
	pressCommand,
} from "./rows";
import {
	AGENT_ROW_HEIGHT,
	CAPTION_SIZE,
	INSET,
	IconColumn,
	SectionLabel,
	TEXT_SIZE,
} from "./sectionParts";

const AGES_KEY = "agents.changed";
const AGE_TICK_MS: int32 = 30000;

export function agentRowsOf(h: HaroSurface): Accessor<SidebarRow[]> {
	const ages = readAges(h.store.get(AGES_KEY));
	return createMemo((prev: SidebarRow[] | null): SidebarRow[] => {
		const hosts = h.hosts();
		if (trackAges(ages, hosts, Date.now())) {
			h.store.set(AGES_KEY, agesText(ages));
		}
		return agentRows(hosts, ages);
	});
}

export function AgentGroupRow(props: {
	row: RowOf;
	size?: float64;
}): NeonNode {
	return <View style={{ height: 22, marginTop: 6, paddingLeft: INSET,
		flexShrink: 0, justifyContent: "center" }}>
		<ChromeCaption size={props.size ?? CAPTION_SIZE}
			text={props.row().text} color={CHROME_MUTED} />
	</View>;
}

export function AgentRowFrame(props: {
	haro: HaroSurface;
	row: RowOf;
	children: NeonNode;
}): NeonNode {
	const h = props.haro;
	const pressed = (e: NeonEvent): void => {
		const command = props.row().pressCommand();
		if (e.button == 1 && command !== null) { h.run(command); }
	};
	return <View style={{
		flexDirection: "row", height: AGENT_ROW_HEIGHT, marginBottom: 1,
		alignItems: "center", flexShrink: 0,
		paddingLeft: INSET, paddingRight: 6, borderRadius: 8,
		backgroundColor: props.row().role == RowRole.Selected
			? CHROME_SELECTED : h.theme().background,
	}} onPointerDown={pressed}>
		{props.children}
	</View>;
}

export function AgentAppIcon(props: { row: RowOf }): NeonNode {
	return <IconColumn>
		<AgentIcon app={props.row().app} small={false} />
	</IconColumn>;
}

export function AgentName(props: { row: RowOf; size?: float64 }): NeonNode {
	return <View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
		<ChromeText size={props.size ?? TEXT_SIZE} text={props.row().text}
			color={props.row().role == RowRole.Dim
				? CHROME_MUTED : CHROME_FOREGROUND} />
	</View>;
}

export function AgentDetail(props: { row: RowOf; size?: float64 }): NeonNode {
	return <Show when={props.row().detail != ""}>
		<View style={{ flexShrink: 1, minWidth: 0, marginLeft: 6 }}>
			<ChromeCaption size={props.size ?? CAPTION_SIZE}
				text={props.row().detail} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function AgentAge(props: {
	row: RowOf;
	now: Accessor<float64>;
	size?: float64;
}): NeonNode {
	return <Show when={props.row().since > 0}>
		<View style={{ flexShrink: 0, marginLeft: 6 }}>
			<ChromeCaption size={props.size ?? CAPTION_SIZE} color={CHROME_MUTED}
				text={duration(props.now() - props.row().since)} />
		</View>
	</Show>;
}

export function AgentState(props: {
	row: RowOf;
	showLabel?: boolean;
}): NeonNode {
	return <View style={{ marginLeft: 6 }}>
		<AgentStatus state={props.row().state}
			showLabel={props.showLabel ?? true} />
	</View>;
}

export function AgentRow(props: {
	haro: HaroSurface;
	row: RowOf;
	now: Accessor<float64>;
}): NeonNode {
	return <AgentRowFrame haro={props.haro} row={props.row}>
		<AgentAppIcon row={props.row} />
		<AgentName row={props.row} />
		<AgentDetail row={props.row} />
		<AgentAge row={props.row} now={props.now} />
		<AgentState row={props.row} />
	</AgentRowFrame>;
}

function ageClock(): Accessor<float64> {
	const [now, setNow] = createSignal<float64>(Date.now());
	const tick = setInterval((): void => { setNow(Date.now()); }, AGE_TICK_MS);
	onCleanup((): void => { clearInterval(tick); });
	return now;
}

function metadataErrors(hosts: SidebarHost[]): string {
	return hosts
		.map((host: SidebarHost): string => host.metadataError)
		.filter((error: string): boolean => error != "")
		.join(" · ");
}

function AgentListNotes(props: {
	empty: Accessor<boolean>;
	errors: Accessor<string>;
}): NeonNode {
	return <View style={{ paddingLeft: INSET, flexShrink: 0 }}>
		<ChromeCaption size={CAPTION_SIZE} color={CHROME_MUTED}
			text={props.empty() ? "No reported agents" : ""} />
		<ChromeCaption size={CAPTION_SIZE} color={CHROME_ALERT}
			text={props.errors()} />
	</View>;
}

export function AgentList(props: {
	haro: HaroSurface;
	children: (row: RowOf, now: Accessor<float64>) => NeonNode;
}): NeonNode {
	const h = props.haro;
	const agents = agentRowsOf(h);
	const now = ageClock();
	return <ScrollView style={{ flexGrow: 1, flexShrink: 1, minHeight: 0 }}>
		<ForKeyedBy each={agents()} keyed={(r: SidebarRow): string => r.key}
			usesIndex={false}>
			{(item: RowOf, index: Accessor<number>): NeonNode =>
				<Show when={item().kind == RowKind.Group}
					fallback={props.children(item, now)}>
					<AgentGroupRow row={item} />
				</Show>}
		</ForKeyedBy>
		<AgentListNotes empty={agents().length == 0}
			errors={metadataErrors(h.hosts())} />
	</ScrollView>;
}

export function AgentsSection(props: { haro: HaroSurface }): NeonNode {
	return <View style={{ flexDirection: "column", flexGrow: 1, flexShrink: 1,
		minHeight: 0 }}>
		<SectionLabel text="Agents" />
		<AgentList haro={props.haro}>
			{(row: RowOf, now: Accessor<float64>): NeonNode =>
				<AgentRow haro={props.haro} row={row} now={now} />}
		</AgentList>
	</View>;
}
