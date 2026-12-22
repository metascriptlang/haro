import {
	Accessor, createSignal, untrack,
} from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import {
	NeonEvent, stopPropagation,
} from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import {
	TextInput, View,
} from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AgentStatus, AppCommandKind, ChromeIcon, ChromeText, HaroSurface,
	HostTab, ProgramState, CHROME_ALERT, CHROME_FOREGROUND, CHROME_HAIRLINE,
	CHROME_MUTED, CHROME_SELECTED, ICON_CLOSE, ICON_TERMINAL,
} from "../../../../surface/surface";
import { TabOf } from "./tabItem";
import { DOUBLE_CLICK_MS } from "./titleStrip";

const TAB_PADDING: float64 = 3;
export const TAB_HEIGHT: float64 = 20 + 2 * TAB_PADDING;
export const TAB_RADIUS: float64 = 7;

function TabRenameInput(props: {
	title: Accessor<string>;
	onSubmit: (title: string) => void;
	onCancel: () => void;
}): NeonNode {
	const [draft, setDraft] = createSignal<string>(
		untrack((): string => props.title()),
	);
	return <View onPointerDown={(e: NeonEvent): void => {
		e.stopPropagation();
	}}><TextInput autoFocus={true} value={draft()} placeholder="Tab number"
		style={{ width: 140, height: 24, fontFamily: "Haro UI", fontSize: 12,
			color: CHROME_FOREGROUND, backgroundColor: CHROME_SELECTED }}
		onChangeText={(text: string): void => { setDraft(text); }}
		onSubmitEditing={(e: NeonEvent): void => { props.onSubmit(draft()); }}
		onKeyDown={(e: NeonEvent): void => {
			e.stopPropagation();
			if (e.code == "Escape") { props.onCancel(); }
		}}
		onBlur={(e: NeonEvent): void => { props.onCancel(); }}
	/></View>;
}

function renaming(h: HaroSurface, at: HostTab): boolean {
	const editing = h.tabRename();
	return editing !== null && editing.host == at.host && editing.tab == at.tab;
}

function tabPress(h: HaroSurface, tab: TabOf): (e: NeonEvent) => void {
	let previous: HostTab | null = null;
	let clickedAt: float64 = 0;
	const selected = (at: HostTab): void => {
		h.run({ kind: AppCommandKind.SelectTab, tab: at });
		const now = Date.now();
		const last = previous;
		const elapsed = now - clickedAt;
		if (last !== null && last.host == at.host && last.tab == at.tab &&
			elapsed >= 0 && elapsed <= DOUBLE_CLICK_MS) {
			previous = null;
			h.run({ kind: AppCommandKind.BeginTabRename, tab: at });
			return;
		}
		previous = at;
		clickedAt = now;
	};
	return (e: NeonEvent): void => {
		const at = tab().at;
		if (e.button == 1) {
			selected(at);
		} else if (e.button == 3) {
			h.run({ kind: AppCommandKind.CloseTabAt, tab: at });
		}
	};
}

export function TabFrame(props: {
	haro: HaroSurface;
	tab: TabOf;
	children: NeonNode;
}): NeonNode {
	const press = tabPress(props.haro, props.tab);
	return <View style={{
		flexDirection: "row", alignItems: "center", flexShrink: 0,
		height: TAB_HEIGHT, maxWidth: 200, marginRight: 2,
		paddingTop: TAB_PADDING, paddingBottom: TAB_PADDING,
		paddingLeft: 12, paddingRight: props.tab().active ? 6 : 14,
		borderRadius: TAB_RADIUS, borderWidth: 1,
		borderColor: props.tab().active ? CHROME_HAIRLINE : "transparent",
		backgroundColor: props.tab().active
			? CHROME_SELECTED : props.haro.theme().background,
	}} onPointerDown={press}>
		{props.children}
	</View>;
}

export function TabIcon(props: { tab: TabOf }): NeonNode {
	return <View style={{ marginRight: 6, flexShrink: 0 }}>
		<Show when={props.tab().reported} fallback={
			<ChromeIcon icon={ICON_TERMINAL} color={CHROME_FOREGROUND} />}>
			<AgentIcon app={props.tab().app} small={false} />
		</Show>
	</View>;
}

export function TabTitle(props: {
	haro: HaroSurface;
	tab: TabOf;
	size?: float64;
}): NeonNode {
	const h = props.haro;
	const submit = (title: string): void => {
		h.run({ kind: AppCommandKind.SetTabTitle, tab: props.tab().at, title });
	};
	const cancel = (): void => {
		if (renaming(h, props.tab().at)) {
			h.run({ kind: AppCommandKind.CancelTabRename });
		}
	};
	return <Show when={renaming(h, props.tab().at)} fallback={
		<ChromeText inkCentred={true} size={props.size}
			text={props.tab().zoomed ? `${props.tab().title} Z` : props.tab().title}
			color={props.tab().active ? CHROME_FOREGROUND : CHROME_MUTED} />
	}>
		<TabRenameInput title={h.tabRename()?.title ?? ""}
			onSubmit={submit} onCancel={cancel} />
	</Show>;
}

export function TabState(props: { tab: TabOf }): NeonNode {
	return <Show when={props.tab().reported &&
		props.tab().state != ProgramState.Idle}>
		<View style={{ marginLeft: 6, flexShrink: 0 }}>
			<AgentStatus state={props.tab().state} slotSize={18} showLabel={false} />
		</View>
	</Show>;
}

export function TabAttention(props: { tab: TabOf }): NeonNode {
	return <Show when={props.tab().attention && !props.tab().reported}>
		<View style={{ marginLeft: 6, width: 6, height: 6, borderRadius: 3,
			flexShrink: 0, backgroundColor: CHROME_ALERT }} />
	</Show>;
}

export function TabClose(props: { haro: HaroSurface; tab: TabOf }): NeonNode {
	return <Show when={props.tab().active}>
		<View style={{ width: 20, height: 20, flexShrink: 0,
			marginLeft: 4, alignItems: "center", justifyContent: "center" }}
			onPointerDown={(e: NeonEvent): void => {
				e.stopPropagation();
				if (e.button == 1 || e.button == 3) {
					props.haro.run({
						kind: AppCommandKind.CloseTabAt, tab: props.tab().at,
					});
				}
			}}>
			<ChromeIcon icon={ICON_CLOSE} color={CHROME_MUTED} />
		</View>
	</Show>;
}

export function Tab(props: { haro: HaroSurface; tab: TabOf }): NeonNode {
	return <TabFrame haro={props.haro} tab={props.tab}>
		<TabIcon tab={props.tab} />
		<TabTitle haro={props.haro} tab={props.tab} />
		<TabState tab={props.tab} />
		<TabAttention tab={props.tab} />
		<TabClose haro={props.haro} tab={props.tab} />
	</TabFrame>;
}
