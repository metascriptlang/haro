import { createSignal } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import {
	Pressable, View,
} from "../../../../../../neon/src/components/primitives";
import {
	AppCommand, AppCommandKind, ChromeIcon, HaroSurface, TitleButtons,
	CHROME_FOREGROUND, CHROME_MUTED, ICON_CLOSE,
} from "../../../../surface/surface";

// Windows gives each title bar button this width, and people aim by it.
export const WINDOW_BUTTON_WIDTH: float64 = 46;
const BUTTON_COUNT: int32 = 3;
const GLYPH: float64 = 10;
const BEHIND: float64 = 2;
const HOVERED = "#ffffff1a";
const CLOSE_HOVERED = "#c42b1c";
const ON_CLOSE_HOVERED = "#ffffff";

export function windowButtonsWidth(h: HaroSurface): float64 {
	return h.titleBar().buttons == TitleButtons.None
		? 0 : BUTTON_COUNT * WINDOW_BUTTON_WIDTH;
}

function WindowButton(props: {
	haro: HaroSurface;
	command: AppCommand;
	hovered: string;
	children: (hovered: () => boolean) => NeonNode;
}): NeonNode {
	const [hovered, setHovered] = createSignal<boolean>(false);
	return <Pressable style={{ width: WINDOW_BUTTON_WIDTH, flexShrink: 0,
		alignSelf: "stretch", alignItems: "center", justifyContent: "center",
		backgroundColor: hovered() ? props.hovered : "transparent" }}
		onHoverIn={(e: NeonEvent): void => { setHovered(true); }}
		onHoverOut={(e: NeonEvent): void => { setHovered(false); }}
		onPress={(e: NeonEvent): void => { props.haro.run(props.command); }}>
		{props.children(hovered)}
	</Pressable>;
}

function Outline(props: { at: float64; hidden: boolean }): NeonNode {
	return <View style={{ position: "absolute", left: props.at,
		top: props.at == 0 ? BEHIND : 0, width: GLYPH - BEHIND,
		height: GLYPH - BEHIND, borderWidth: 1, borderColor: CHROME_MUTED,
		opacity: props.hidden ? 0.5 : 1 }} />;
}

// Minimize, maximize or restore, and close, at the end of the tabs' row, where
// Haro's row covers the system's title bar and the system draws none.
export function WindowButtons(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const restores = (): boolean =>
		h.titleBar().buttons == TitleButtons.Restore;
	return <Show when={h.titleBar().buttons != TitleButtons.None}>
		<View style={{ flexDirection: "row", alignSelf: "stretch",
			flexShrink: 0 }}>
			<WindowButton haro={h} hovered={HOVERED}
				command={{ kind: AppCommandKind.MinimizeWindow }}>
				{(hovered: () => boolean): NeonNode =>
					<View style={{ width: GLYPH, height: 1,
						backgroundColor: CHROME_MUTED }} />}
			</WindowButton>
			<WindowButton haro={h} hovered={HOVERED}
				command={{ kind: AppCommandKind.ToggleMaximizeWindow }}>
				{(hovered: () => boolean): NeonNode => <Show when={restores()}
					fallback={<View style={{ width: GLYPH, height: GLYPH,
						borderWidth: 1, borderColor: CHROME_MUTED }} />}>
					<View style={{ width: GLYPH, height: GLYPH }}>
						<Outline at={BEHIND} hidden={true} />
						<Outline at={0} hidden={false} />
					</View>
				</Show>}
			</WindowButton>
			<WindowButton haro={h} hovered={CLOSE_HOVERED}
				command={{ kind: AppCommandKind.CloseWindow }}>
				{(hovered: () => boolean): NeonNode => <ChromeIcon icon={ICON_CLOSE}
					color={hovered() ? ON_CLOSE_HOVERED : CHROME_FOREGROUND} />}
			</WindowButton>
		</View>
	</Show>;
}
