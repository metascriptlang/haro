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
export const ICON_SYNC = "\ue046";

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
	const glyph = (): NeonNode => <Show when={props.small}
		fallback={<ChromeIcon icon={mark().icon} color={mark().color} />}>
		<ChromeSmallIcon icon={mark().icon} color={mark().color} />
	</Show>;
	return <Show when={props.app() == "Pi"} fallback={glyph()}>
		<View style={{ flexShrink: 0, transform: "scale(0.8)" }}>{glyph()}</View>
	</Show>;
}

test "known agents draw their own mark and others the generic agent" {
	assert agentMark("Claude Code").icon == "\uf500";
	assert agentMark("Codex").icon == "\uf501";
	assert agentMark("Pi").icon == "\uf502";
	assert agentMark("aider").icon == ICON_AGENT;
}

const SPIN_STEP_MS: int32 = SPIN_MS / (SPINNER_FRAMES.length as int32);

export function spinFrameAt(ms: float64): int32 {
	return (Math.floor(ms / SPIN_STEP_MS) % SPINNER_FRAMES.length) as int32;
}

function spinFrame(): Accessor<int32> {
	const [frame, setFrame] = createSignal<int32>(spinFrameAt(Date.now()));
	let timer: number = -1;
	const first = setTimeout((): void => {
		setFrame(spinFrameAt(Date.now()));
		timer = setInterval((): void => { setFrame(spinFrameAt(Date.now())); }, SPIN_STEP_MS);
	}, SPIN_STEP_MS - Date.now() % SPIN_STEP_MS);
	onCleanup((): void => {
		clearTimeout(first);
		clearInterval(timer);
	});
	return frame;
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

const AGENT_STATUS_SIZE: float64 = 8.1;
const STATUS_INSET = 3.5;

function statusRing(size: float64, color: string): NeonNode {
	return <View style={{
		position: "absolute", left: 0, top: 0,
		width: size, height: size, borderRadius: size / 2,
		borderWidth: size / 6, borderColor: color,
	}} />;
}

function WorkingArc(props: { size: float64 }): NeonNode {
	const frame = spinFrame();
	const size = props.size;
	return <View style={{
		position: "absolute", left: 0, top: 0,
		width: size, height: size,
		transform: `rotate(${frame() * 360 / SPINNER_FRAMES.length}deg)`,
	}}>
		<View style={{ height: size / 2, overflow: "hidden" }}>
			{statusRing(size, CHROME_BUSY)}
		</View>
	</View>;
}

export function StatusDot(props: {
	fill: Accessor<string | null>;
	ring: Accessor<string | null>;
	spinning: Accessor<boolean>;
	size?: float64;
	slotSize?: float64;
}): NeonNode {
	const size = props.size ?? AGENT_STATUS_SIZE;
	const slot = props.slotSize ?? size + 2 * STATUS_INSET;
	return <View style={{ width: slot, height: slot, alignItems: "center",
		justifyContent: "center", flexShrink: 0 }}>
		<View style={{ width: size, height: size, borderRadius: size / 2,
			backgroundColor: props.fill() }}>
			<Show when={props.ring() !== null}>
				{statusRing(size, props.ring() ?? CHROME_IDLE)}
			</Show>
			<Show when={props.spinning()}><WorkingArc size={size} /></Show>
		</View>
	</View>;
}

export function AgentStatus(props: {
	state: Accessor<ProgramState>;
	size?: float64;
	slotSize?: float64;
	showLabel: boolean;
}): NeonNode {
	const working = (): boolean => props.state() == ProgramState.Working;
	return <Show when={props.showLabel && needsYou(props.state())} fallback={
		<StatusDot size={props.size} slotSize={props.slotSize}
			fill={props.state() == ProgramState.Done ? CHROME_DONE :
				needsYou(props.state()) ? CHROME_ALERT : null}
			ring={working() || props.state() == ProgramState.Idle ? CHROME_IDLE : null}
			spinning={working()} />}>
		<NeedsYou />
	</Show>;
}
