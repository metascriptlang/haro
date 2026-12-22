import { Accessor, untrack } from "../../../../../../neon/src/core/signal";
import {
	createEffect,
	onSettled,
} from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import {
	ForKeyedBy,
	Show,
} from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	Pressable,
	ScrollView,
	ScrollViewHandle,
	Text,
	TextInput,
	TextInputHandle,
	View,
} from "../../../../../../neon/src/components/primitives";
import {
	AgentFinderView,
	AgentIcon,
	AgentStatus,
	AppCommandKind,
	CARD_RADIUS,
	CHROME_BORDER,
	CHROME_FOREGROUND,
	CHROME_MUTED,
	CHROME_PANEL,
	CHROME_SELECTED,
	CHROME_STRONG,
	ChromeCaption,
	ChromeIcon,
	ChromeText,
	FoundAgent,
	FoundSession,
	HaroSurface,
	HostId,
	ICON_SEARCH,
	PaneId,
	SidebarAgent,
	ViewTheme,
	foundAgents,
	foundSessions,
} from "../../../../surface/surface";
import { CHROME_FONT_FAMILY } from "../../../theme";
import { avatarColor, avatarInitial } from "../../ui/avatar";
import {
	AGENT_HEIGHT,
	FinderRow,
	HEAD_HEIGHT,
	LIST_HEIGHT,
	finderRows,
	scrolledTo,
} from "./finderRows";

const CARD_WIDTH: float64 = 640;
const CARD_TOP: float64 = 40;
const CARD_PADDING: float64 = 18;

function SessionHead(props: { session: Accessor<FoundSession> }): NeonNode {
	const s = props.session;
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: HEAD_HEIGHT, paddingLeft: 10, paddingTop: 10, paddingBottom: 3,
		flexShrink: 0 }}>
		<View style={{ width: 18, height: 18, borderRadius: 5, marginRight: 8,
			alignItems: "center", justifyContent: "center",
			backgroundColor: avatarColor(s().host, s().session) }}>
			<ChromeCaption text={avatarInitial(s().name)} color="#ffffff" />
		</View>
		<ChromeCaption color={CHROME_MUTED} text={s().machine == ""
			? s().name : `${s().name} · ${s().machine}`} />
	</View>;
}

function AgentLine(props: {
	agent: Accessor<SidebarAgent>;
	picked: Accessor<boolean>;
	onPress: () => void;
}): NeonNode {
	const a = props.agent;
	return <Pressable style={{ flexDirection: "row", alignItems: "center",
		height: AGENT_HEIGHT, marginLeft: 4, marginRight: 4, paddingLeft: 10,
		paddingRight: 10, borderRadius: 7, flexShrink: 0,
		backgroundColor: props.picked() ? CHROME_SELECTED : CHROME_PANEL }}
		onPress={(): void => { props.onPress(); }}>
		<View style={{ marginRight: 10 }}>
			<AgentIcon app={a().app} small={false} />
		</View>
		<View style={{ flexGrow: 1, flexShrink: 1, minWidth: 0 }}>
			<ChromeText text={a().title}
				color={a().focused ? CHROME_STRONG : CHROME_FOREGROUND} />
		</View>
		<Show when={a().message != ""}>
			<View style={{ flexShrink: 1, minWidth: 0, maxWidth: 200,
				marginLeft: 10 }}>
				<ChromeCaption text={a().message} color={CHROME_MUTED} />
			</View>
		</Show>
		<View style={{ flexShrink: 0, marginLeft: 10 }}>
			<ChromeCaption text={a().app} color={CHROME_MUTED} />
		</View>
		<View style={{ marginLeft: 8 }}>
			<AgentStatus state={a().state} showLabel={true} />
		</View>
	</Pressable>;
}

function FinderTitle(props: { onClose: () => void }): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center" }}>
		<View style={{ flexGrow: 1 }}>
			<Text numberOfLines={1} style={{ fontFamily: CHROME_FONT_FAMILY,
				fontSize: 15, height: 20 }}
				spans={[{ text: "Go to agent", style: { color: CHROME_STRONG } }]} />
		</View>
		<Pressable style={{ paddingLeft: 6, paddingRight: 6, paddingTop: 2,
			paddingBottom: 2, borderRadius: 5 }} onPress={props.onClose}>
			<ChromeCaption text="Esc" color={CHROME_MUTED} />
		</Pressable>
	</View>;
}

function FinderSearch(props: {
	filter: Accessor<string>;
	theme: Accessor<ViewTheme>;
	onFilter: (text: string) => void;
}): NeonNode {
	let field: TextInputHandle | null = null;
	onSettled((): Cleanup | null => {
		field?.focus();
		return null;
	});
	return <View style={{ flexDirection: "row", alignItems: "center",
		height: 36, flexShrink: 0, paddingLeft: 10, paddingRight: 10,
		borderRadius: 9, borderWidth: 1, borderColor: props.theme().accent,
		backgroundColor: props.theme().background }}>
		<View style={{ marginRight: 8 }}>
			<ChromeIcon icon={ICON_SEARCH} color={CHROME_MUTED} />
		</View>
		<TextInput ref={(handle: TextInputHandle): void => { field = handle; }}
			value={props.filter()}
			placeholder="Agent, session, repository or machine"
			style={{ flexGrow: 1, height: 22, fontFamily: CHROME_FONT_FAMILY,
				fontSize: 13, color: CHROME_STRONG,
				backgroundColor: props.theme().background }}
			onChangeText={(text: string): void => { props.onFilter(text); }} />
	</View>;
}

function FinderList(props: {
	rows: Accessor<FinderRow[]>;
	picked: Accessor<int32>;
	filter: Accessor<string>;
	onChoose: (at: int32) => void;
}): NeonNode {
	let list: ScrollViewHandle | null = null;
	let from: float64 = 0;
	createEffect(
		(): float64 => scrolledTo(props.rows(), props.picked(),
			untrack((): float64 => from)),
		(to: float64, was: float64 | null): Cleanup | null => {
			if (to != from) { list?.scrollTo({ y: to, animated: false }); }
			from = to;
			return null;
		},
	);
	const row = (r: Accessor<FinderRow>, index: Accessor<number>): NeonNode =>
		<Show when={r().agent !== null}
			fallback={<SessionHead session={r().session} />}>
			<AgentLine agent={r().agent as SidebarAgent}
				picked={r().at == props.picked()}
				onPress={(): void => { props.onChoose(r().at); }} />
		</Show>;
	return <ScrollView
		style={{ flexGrow: 0, flexShrink: 1, maxHeight: LIST_HEIGHT }}
		ref={(handle: ScrollViewHandle): void => { list = handle; }}>
		<ForKeyedBy each={props.rows()} keyed={(r: FinderRow): string => r.key}
			usesIndex={false}>
			{row}
		</ForKeyedBy>
		<Show when={props.rows().length == 0}>
			<View style={{ paddingLeft: 16, paddingTop: 14, paddingBottom: 14 }}>
				<ChromeText color={CHROME_MUTED} text={props.filter() == ""
					? "No reported agents"
					: `No agent matches "${props.filter()}"`} />
			</View>
		</Show>
	</ScrollView>;
}

function FinderCard(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const finder = (): AgentFinderView =>
		h.agentFinder() ?? { filter: "", picked: 0 };
	const sessions = (): FoundSession[] =>
		foundSessions(h.hosts(), finder().filter);
	const found = (): FoundAgent[] => foundAgents(sessions());
	const picked = (): int32 =>
		Math.min(finder().picked, (found().length as int32) - 1) as int32;
	const choose = (at: int32): void => {
		const chosen = found()[at];
		h.run({ kind: AppCommandKind.ChooseAgent, pane: {
			host: chosen.host as HostId, pane: chosen.agent.pane as PaneId,
		} });
	};
	const close = (): void => {
		h.run({ kind: AppCommandKind.DismissAgentFinder });
	};
	const step = (by: int32): void => {
		h.run({ kind: AppCommandKind.StepAgent, by: by });
	};
	const key = (e: NeonEvent): void => {
		match (e.code) {
			"ArrowUp" => { step(-1); },
			"ArrowDown" => { step(1); },
			"Enter" | "NumpadEnter" => {
				if (found().length > 0) { choose(picked()); }
			},
			"Escape" => { close(); },
			_ => { return; },
		}
		e.stopPropagation();
	};
	return <View style={{ position: "absolute", top: 0, left: 0, right: 0,
		bottom: 0 }}>
		<Pressable style={{ position: "absolute", top: 0, left: 0, right: 0,
			bottom: 0 }} onPress={close} />
		<View style={{ position: "absolute", top: 0, left: 0, right: 0, bottom: 0,
			alignItems: "center", paddingTop: CARD_TOP,
			pointerEvents: "box-none" }}>
			<View style={{ width: CARD_WIDTH, maxWidth: "90%",
				padding: CARD_PADDING, gap: 10, borderRadius: CARD_RADIUS,
				borderWidth: 1, borderColor: CHROME_BORDER,
				backgroundColor: CHROME_PANEL, overflow: "hidden" }}
				onKeyDown={key}>
				<FinderTitle onClose={close} />
				<FinderSearch filter={finder().filter} theme={h.theme()}
					onFilter={(text: string): void => {
						h.run({ kind: AppCommandKind.FilterAgents, filter: text });
					}} />
				<FinderList rows={finderRows(sessions())} picked={picked()}
					filter={finder().filter} onChoose={choose} />
			</View>
		</View>
	</View>;
}

export function AgentFinder(props: { haro: HaroSurface }): NeonNode {
	return <Show when={props.haro.agentFinder() !== null}>
		<FinderCard haro={props.haro} />
	</Show>;
}
