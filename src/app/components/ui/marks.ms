import { Accessor } from "../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../neon/src/render/node";
import { Show } from "../../../../../neon/src/macros/ui/flow";
import { View } from "../../../../../neon/src/components/primitives";
import { ProgramState } from "../../../vt/programStatus";
import { ChromeIcon, ChromeSmallIcon } from "./chromeText";
import { CHROME_ALERT, CHROME_BUSY, CHROME_DONE, CHROME_MUTED } from "../../theme";

export const ICON_MONITOR = "\ue11d";
export const ICON_PLUS = "\ue13d";
export const ICON_CHEVRON_DOWN = "\ue06d";
export const ICON_CHEVRON_RIGHT = "\ue06f";
export const ICON_PANEL_LEFT = "\ue12a";
export const ICON_SETTINGS = "\ue154";
export const ICON_TERMINAL = "\ue181";
export const ICON_BRANCH = "\ue0e2";
export const ICON_CLOSE = "\ue1b2";
export const ICON_AGENT = "\ue1bb";
export const ICON_IDLE = "\ue076";
export const ICON_WORKING = "\ue10a";
export const ICON_ALERT = "\ue077";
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

export function StateMark(props: { state: Accessor<ProgramState> }): NeonNode {
	const is = (s: ProgramState): boolean => props.state() == s;
	return <View style={{ width: 16, height: 16, flexShrink: 0,
		alignItems: "center", justifyContent: "center" }}>
		<Show when={is(ProgramState.Blocked) || is(ProgramState.Error)}>
			<ChromeIcon icon={ICON_ALERT} color={CHROME_ALERT} />
		</Show>
		<Show when={is(ProgramState.Working)}>
			<ChromeIcon icon={ICON_WORKING} color={CHROME_BUSY} />
		</Show>
		<Show when={is(ProgramState.Done)}>
			<View style={{ width: 7, height: 7, borderRadius: 4,
				backgroundColor: CHROME_DONE }} />
		</Show>
		<Show when={is(ProgramState.Idle)}>
			<ChromeIcon icon={ICON_IDLE} color={CHROME_MUTED} />
		</Show>
	</View>;
}
