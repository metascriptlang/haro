import { Accessor, untrack } from "../../../../../../neon/src/core/signal";
import { createEffect, onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { ForKeyedBy, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	Pressable, ScrollView, ScrollViewHandle, Text, TextInput, TextInputHandle, View,
} from "../../../../../../neon/src/components/primitives";
import {
	AgentFinderView, AgentIcon, AppCommandKind, CARD_RADIUS, CHROME_BORDER, CHROME_FOREGROUND,
	CHROME_MUTED, CHROME_PANEL, CHROME_SELECTED, CHROME_STRONG, ChromeCaption, ChromeIcon,
	ChromeText, FoundAgent, FoundSession, HaroSurface, HostId, ICON_SEARCH, PaneId, ProgramNeed,
	ProgramState,
	SidebarAgent, AgentStatus, foundAgents, foundSessions,
} from "../../../../surface/surface";
import { CHROME_FONT_FAMILY } from "../../../theme";
import { avatarColor, avatarInitial } from "../sidebar/sidebar";

const CARD_WIDTH: float64 = 640;
const CARD_TOP: float64 = 40;
const CARD_PADDING: float64 = 18;
const LIST_HEIGHT: float64 = 320;
const HEAD_HEIGHT: float64 = 29;
const AGENT_HEIGHT: float64 = 32;

export struct FinderRow {
	key: string;
	session: FoundSession;
	agent: SidebarAgent | null;
	at: int32;
	top: float64;
}

export function finderRows(sessions: FoundSession[]): FinderRow[] {
	const rows: FinderRow[] = [];
	let at: int32 = 0;
	let top: float64 = 0;
	for (const s of sessions) {
		rows.push({ key: `${s.host}:session:${s.session}`, session: s, agent: null, at: -1, top: top });
		top += HEAD_HEIGHT;
		for (const a of s.agents) {
			rows.push({ key: `${s.host}:pane:${a.pane}:agent:${a.id}`, session: s, agent: a,
				at: at, top: top });
			at += 1;
			top += AGENT_HEIGHT;
		}
	}
	return rows;
}

export function scrolledTo(rows: FinderRow[], picked: int32, from: float64): float64 {
	const row = rows.find((r: FinderRow): boolean => r.at == picked);
	if (row === null) { return 0; }
	const above = row.at == 0 ? 0 : row.top;
	if (above < from) { return above; }
	const below = row.top + AGENT_HEIGHT - LIST_HEIGHT;
	return below > from ? below : from;
}

function SessionHead(props: { session: Accessor<FoundSession> }): NeonNode {
	const s = props.session;
	return <View style={{ flexDirection: "row", alignItems: "center", height: HEAD_HEIGHT,
		paddingLeft: 10, paddingTop: 10, paddingBottom: 3, flexShrink: 0 }}>
		<View style={{ width: 18, height: 18, borderRadius: 5, marginRight: 8,
			alignItems: "center", justifyContent: "center",
			backgroundColor: avatarColor(s().host, s().session) }}>
			<ChromeCaption text={avatarInitial(s().name)} color="#ffffff" />
		</View>
		<ChromeCaption text={s().machine == "" ? s().name : `${s().name} · ${s().machine}`}
			color={CHROME_MUTED} />
	</View>;
}

function AgentLine(props: {
	agent: Accessor<SidebarAgent>;
	picked: Accessor<boolean>;
	onPress: () => void;
}): NeonNode {
	const a = props.agent;
	return <Pressable style={{ flexDirection: "row", alignItems: "center", height: AGENT_HEIGHT,
		marginLeft: 4, marginRight: 4, paddingLeft: 10, paddingRight: 10, borderRadius: 7,
		flexShrink: 0, backgroundColor: props.picked() ? CHROME_SELECTED : CHROME_PANEL }}
		onPress={(): void => { props.onPress(); }}>
		<View style={{ marginRight: 10 }}><AgentIcon app={a().app} small={false} /></View>
		<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
			<ChromeText text={a().title} color={a().focused ? CHROME_STRONG : CHROME_FOREGROUND} />
		</View>
		<Show when={a().message != ""}>
			<View style={{ flexShrink: 1, minWidth: 0, maxWidth: 200, marginLeft: 10 }}>
				<ChromeCaption text={a().message} color={CHROME_MUTED} />
			</View>
		</Show>
		<View style={{ flexShrink: 0, marginLeft: 10 }}>
			<ChromeCaption text={a().app} color={CHROME_MUTED} />
		</View>
		<View style={{ marginLeft: 8 }}><AgentStatus state={a().state} showLabel={true} /></View>
	</Pressable>;
}

export function AgentFinder(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	return <Show when={h.agentFinder() !== null}>
		<FinderCard haro={h} />
	</Show>;
}

function FinderCard(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const finder = (): AgentFinderView => h.agentFinder() ?? { filter: "", picked: 0 };
	const sessions = (): FoundSession[] => foundSessions(h.hosts(), finder().filter);
	const rows = (): FinderRow[] => finderRows(sessions());
	const found = (): FoundAgent[] => foundAgents(sessions());
	const picked = (): int32 => Math.min(finder().picked, (found().length as int32) - 1) as int32;
	const choose = (f: FoundAgent): void => {
		h.run({ kind: AppCommandKind.ChooseAgent,
			pane: { host: f.host as HostId, pane: f.agent.pane as PaneId } });
	};
	const close = (): void => { h.run({ kind: AppCommandKind.DismissAgentFinder }); };
	const key = (e: NeonEvent): void => {
		match (e.code) {
			"ArrowUp" => { h.run({ kind: AppCommandKind.StepAgent, by: -1 }); },
			"ArrowDown" => { h.run({ kind: AppCommandKind.StepAgent, by: 1 }); },
			"Enter" | "NumpadEnter" => {
				const all = found();
				if (all.length > 0) { choose(all[picked()]); }
			},
			"Escape" => { close(); },
			_ => { return; },
		}
		e.stopPropagation();
	};
	let list: ScrollViewHandle | null = null;
	let search: TextInputHandle | null = null;
	onSettled((): Cleanup | null => {
		search?.focus();
		return null;
	});
	let from: float64 = 0;
	createEffect(
		(): float64 => scrolledTo(rows(), picked(), untrack((): float64 => from)),
		(to: float64, was: float64 | null): Cleanup | null => {
			if (to != from && list !== null) { list.scrollTo({ y: to, animated: false }); }
			from = to;
			return null;
		},
	);
	const entry = (r: Accessor<FinderRow>, index: Accessor<number>): NeonNode =>
		<Show when={r().agent !== null} fallback={<SessionHead session={r().session} />}>
			<AgentLine agent={r().agent as SidebarAgent} picked={r().at == picked()}
				onPress={(): void => { choose(found()[r().at]); }} />
		</Show>;
	return <View style={{ position: "absolute", top: 0, left: 0, right: 0, bottom: 0 }}>
		<Pressable style={{ position: "absolute", top: 0, left: 0, right: 0, bottom: 0 }}
			onPress={close} />
		<View style={{ position: "absolute", top: 0, left: 0, right: 0, bottom: 0,
			alignItems: "center", paddingTop: CARD_TOP, pointerEvents: "box-none" }}>
			<View style={{ width: CARD_WIDTH, maxWidth: "90%", padding: CARD_PADDING, gap: 10,
				borderRadius: CARD_RADIUS, borderWidth: 1, borderColor: CHROME_BORDER,
				backgroundColor: CHROME_PANEL, overflow: "hidden" }}
				onKeyDown={key}>
				<View style={{ flexDirection: "row", alignItems: "center" }}>
					<View style={{ flexGrow: 1 }}>
						<Text numberOfLines={1} style={{ fontFamily: CHROME_FONT_FAMILY, fontSize: 15,
							height: 20 }} spans={[{ text: "Go to agent", style: { color: CHROME_STRONG } }]} />
					</View>
					<Pressable style={{ paddingLeft: 6, paddingRight: 6, paddingTop: 2, paddingBottom: 2,
						borderRadius: 5 }} onPress={close}>
						<ChromeCaption text="Esc" color={CHROME_MUTED} />
					</Pressable>
				</View>
				<View style={{ flexDirection: "row", alignItems: "center", height: 36, flexShrink: 0,
					paddingLeft: 10, paddingRight: 10, borderRadius: 9, borderWidth: 1,
					borderColor: h.theme().accent, backgroundColor: h.theme().background }}>
					<View style={{ marginRight: 8 }}><ChromeIcon icon={ICON_SEARCH} color={CHROME_MUTED} /></View>
					<TextInput ref={(field: TextInputHandle): void => { search = field; }} value={finder().filter}
						placeholder="Agent, session, repository or machine"
						style={{ flexGrow: 1, height: 22, fontFamily: CHROME_FONT_FAMILY, fontSize: 13,
							color: CHROME_STRONG, backgroundColor: h.theme().background }}
						onChangeText={(text: string): void => {
							h.run({ kind: AppCommandKind.FilterAgents, filter: text });
						}} />
				</View>
				<ScrollView style={{ flexGrow: 0, flexShrink: 1, maxHeight: LIST_HEIGHT }}
					ref={(s: ScrollViewHandle): void => { list = s; }}>
					<ForKeyedBy each={rows()} keyed={(r: FinderRow): string => r.key} usesIndex={false}>
						{entry}
					</ForKeyedBy>
					<Show when={found().length == 0}>
						<View style={{ paddingLeft: 16, paddingTop: 14, paddingBottom: 14 }}>
							<ChromeText color={CHROME_MUTED} text={finder().filter == ""
								? "No reported agents" : `No agent matches "${finder().filter}"`} />
						</View>
					</Show>
				</ScrollView>
			</View>
		</View>
	</View>;
}

test "rows put each session's head above its agents and number only the agents" {
	const agent = (pane: int32): SidebarAgent => ({
		id: "", pane: pane, session: 1, sessionName: "haro", repo: "", title: "", app: "",
		state: ProgramState.Idle, need: ProgramNeed.None, progress: -1, message: "", focused: false,
	});
	const rows = finderRows([
		{ host: 0, session: 1, name: "haro", machine: "", agents: [agent(1), agent(2)] },
		{ host: 3, session: 1, name: "neon", machine: "build", agents: [agent(4)] },
	]);
	assert rows.length == 5;
	assert rows[0].agent === null && rows[0].at == -1 && rows[0].top == 0;
	assert rows[1].at == 0 && rows[1].top == HEAD_HEIGHT;
	assert rows[3].agent === null && rows[4].at == 2;
	assert rows[4].top == 2 * HEAD_HEIGHT + 2 * AGENT_HEIGHT;
	assert rows[0].key != rows[3].key;
}

test "the list scrolls only as far as it takes to show the picked agent" {
	const agent = (pane: int32): SidebarAgent => ({
		id: "", pane: pane, session: 1, sessionName: "s", repo: "", title: "", app: "",
		state: ProgramState.Idle, need: ProgramNeed.None, progress: -1, message: "", focused: false,
	});
	const many: SidebarAgent[] = [];
	for (let i: int32 = 0; i < 20; i++) { many.push(agent(i)); }
	const rows = finderRows([{ host: 0, session: 1, name: "s", machine: "", agents: many }]);
	assert scrolledTo(rows, 0, 0) == 0;
	assert scrolledTo(rows, 5, 0) == 0;
	const tenth = HEAD_HEIGHT + 10 * AGENT_HEIGHT;
	assert scrolledTo(rows, 10, 0) == tenth + AGENT_HEIGHT - LIST_HEIGHT;
	assert scrolledTo(rows, 10, 200) == 200;
	assert scrolledTo(rows, 2, 200) == HEAD_HEIGHT + 2 * AGENT_HEIGHT;
	assert scrolledTo(rows, 0, 200) == 0;
}
