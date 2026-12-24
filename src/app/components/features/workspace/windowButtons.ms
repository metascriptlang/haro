import { createSignal } from "../../../../../../neon/src/core/signal";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import {
	Pressable, View, ViewHandle,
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
	mounted?: (handle: ViewHandle) => void;
	children: (hovered: () => boolean) => NeonNode;
}): NeonNode {
	const [hovered, setHovered] = createSignal<boolean>(false);
	return <Pressable style={{ width: WINDOW_BUTTON_WIDTH, flexShrink: 0,
		alignSelf: "stretch", alignItems: "center", justifyContent: "center",
		backgroundColor: hovered() ? props.hovered : "transparent" }}
		ref={(handle: ViewHandle): void => { props.mounted?.(handle); }}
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

function ButtonRow(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const restores = (): boolean =>
		h.titleBar().buttons == TitleButtons.Restore;
	let maximize: ViewHandle | null = null;
	const place = (x: float64, y: float64, width: float64, height: float64): void => {
		h.run({ kind: AppCommandKind.PlaceMaximizeButton, x, y, width, height });
	};
	onCleanup((): void => { place(0, 0, 0, 0); });
	return <View style={{ flexDirection: "row", alignSelf: "stretch",
		flexShrink: 0 }}
		onLayout={(e: NeonEvent): void => {
			const at = maximize?.getBoundingClientRect() ?? null;
			if (at !== null) { place(at.x, at.y, at.width, at.height); }
		}}>
		<WindowButton haro={h} hovered={HOVERED}
			command={{ kind: AppCommandKind.MinimizeWindow }}>
			{(hovered: () => boolean): NeonNode =>
				<View style={{ width: GLYPH, height: 1,
					backgroundColor: CHROME_MUTED }} />}
		</WindowButton>
		<WindowButton haro={h} hovered={HOVERED}
			mounted={(handle: ViewHandle): void => { maximize = handle; }}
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
	</View>;
}

// Minimize, maximize or restore, and close, at the end of the tabs' row, where
// Haro's row covers the system's title bar and the system draws none. The
// window is told where maximize is, since Windows 11 opens its snap layouts
// over it.
export function WindowButtons(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	return <Show when={h.titleBar().buttons != TitleButtons.None}>
		<ButtonRow haro={h} />
	</Show>;
}
