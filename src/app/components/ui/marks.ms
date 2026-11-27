import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { onCleanup } from "../../../../../neon/src/core/cleanup";
import { NeonNode } from "../../../../../neon/src/render/node";
import { Show } from "../../../../../neon/src/macros/ui/flow";
import { Text, View } from "../../../../../neon/src/components/primitives";
import { ProgramState } from "../../../vt/programStatus";
import { ChromeIcon, ChromeSmallIcon } from "./chromeText";
import {
	CHROME_ALERT, CHROME_BUSY, CHROME_DONE, CHROME_FONT_FAMILY, CHROME_IDLE, CHROME_MUTED,
} from "../../theme";

export const ICON_MONITOR = "\ue11d";
export const ICON_SERVER = "\uf504";
export const ICON_SEARCH = "\uf505";
export const ICON_PLUS = "\ue13d";
export const ICON_CHEVRON_DOWN = "\ue06d";
export const ICON_CHEVRON_RIGHT = "\ue06f";
export const ICON_PANEL_LEFT = "\ue12a";
export const ICON_SETTINGS = "\ue154";
export const ICON_TERMINAL = "\uf503";
export const ICON_BRANCH = "\ue0e2";
export const ICON_CLOSE = "\ue1b2";
export const ICON_AGENT = "\ue1bb";
export const SPINNER_FRAMES: string[] = [
	"\uf510", "\uf511", "\uf512", "\uf513", "\uf514", "\uf515",
	"\uf516", "\uf517", "\uf518", "\uf519", "\uf51a", "\uf51b",
];
const SPIN_MS: int32 = 900;
export const ICON_SPLIT_RIGHT = "\ue098";
export const ICON_SPLIT_DOWN = "\ue439";
export const ICON_ZOOM = "\ue113";
export const ICON_UNZOOM = "\ue11b";

struct AgentMark {
	icon: string;
	color: string;
}

export function agentMark(app: string): AgentMark {
	return match (app) {
		"Claude Code" => ({ icon: "\uf500", color: "#d97757" }),
		"Codex" => ({ icon: "\uf501", color: "#ffffff" }),
		"Pi" => ({ icon: "\uf502", color: "#ffffff" }),
		_ => ({ icon: ICON_AGENT, color: CHROME_MUTED }),
	};
}

export function AgentIcon(props: { app: Accessor<string>; small: boolean }): NeonNode {
	const mark = (): AgentMark => agentMark(props.app());
	return <Show when={props.small}
		fallback={<ChromeIcon icon={mark().icon} color={mark().color} />}>
		<ChromeSmallIcon icon={mark().icon} color={mark().color} />
	</Show>;
}

test "known agents draw their own mark and others the generic agent" {
	assert agentMark("Claude Code").icon == "\uf500";
	assert agentMark("Codex").icon == "\uf501";
	assert agentMark("Pi").icon == "\uf502";
	assert agentMark("aider").icon == ICON_AGENT;
}

export function Spinner(props: { color: Accessor<string> }): NeonNode {
	const [frame, setFrame] = createSignal<int32>(0);
	const timer = setInterval((): void => {
		setFrame((frame() + 1) % (SPINNER_FRAMES.length as int32));
	}, SPIN_MS / (SPINNER_FRAMES.length as int32));
	onCleanup((): void => { clearInterval(timer); });
	return <ChromeSmallIcon icon={SPINNER_FRAMES[frame()]} color={props.color()} />;
}

function needsYou(state: ProgramState): boolean {
	return state == ProgramState.Blocked || state == ProgramState.Error;
}

export function NeedsYou(): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center", flexShrink: 0,
		height: 18, paddingLeft: 6, paddingRight: 6, borderRadius: 5,
		backgroundColor: `${CHROME_ALERT}26` }}>
		<Text numberOfLines={1} style={{ fontFamily: CHROME_FONT_FAMILY, fontSize: 10.5,
			height: 14 }} spans={[{ text: "Needs you", style: { color: CHROME_ALERT } }]} />
	</View>;
}

export function StateMark(props: { state: Accessor<ProgramState> }): NeonNode {
	const is = (s: ProgramState): boolean => props.state() == s;
	return <Show when={needsYou(props.state())} fallback={
		<View style={{ width: 16, height: 16, flexShrink: 0,
			alignItems: "center", justifyContent: "center" }}>
			<Show when={is(ProgramState.Working)}>
				<Spinner color={CHROME_BUSY} />
			</Show>
			<Show when={is(ProgramState.Done)}>
				<View style={{ width: 7, height: 7, borderRadius: 4,
					backgroundColor: CHROME_DONE }} />
			</Show>
			<Show when={is(ProgramState.Idle)}>
				<View style={{ width: 7, height: 7, borderRadius: 4,
					borderWidth: 1.5, borderColor: CHROME_IDLE }} />
			</Show>
		</View>}>
		<NeedsYou />
	</Show>;
}

export function TabMark(props: { state: Accessor<ProgramState> }): NeonNode {
	return <View style={{ width: 14, height: 14, flexShrink: 0,
		alignItems: "center", justifyContent: "center" }}>
		<Show when={props.state() == ProgramState.Working} fallback={
			<View style={{ width: 6, height: 6, borderRadius: 3,
				backgroundColor: needsYou(props.state()) ? CHROME_ALERT : CHROME_DONE }} />}>
			<Spinner color={CHROME_BUSY} />
		</Show>
	</View>;
}
