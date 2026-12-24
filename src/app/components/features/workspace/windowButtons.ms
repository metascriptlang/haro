import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Show } from "../../../../../../neon/src/macros/ui/flow";
import {
	Pressable, View, ViewHandle,
} from "../../../../../../neon/src/components/primitives";
import {
	AppCommand, AppCommandKind, HaroSurface, TitleButtons,
} from "../../../../surface/surface";
import { WindowGlyph, WindowIcon } from "./windowIcon";

struct ButtonLook {
	background: string;
	glyph: string;
}

struct ButtonLooks {
	hovered: ButtonLook;
	held: ButtonLook;
}

// The size and colours of Windows 11's own dark title bar buttons, so the row
// reads as the system's.
export const WINDOW_BUTTON_WIDTH: float64 = 46;
export const WINDOW_BUTTON_HEIGHT: float64 = 32;
const RESTING: ButtonLook = { background: "transparent", glyph: "#ffffff" };
const WINDOW_INACTIVE: ButtonLook = {
	background: "transparent", glyph: "#ffffff5d",
};
const PLAIN: ButtonLooks = {
	hovered: { background: "#ffffff0f", glyph: "#ffffff" },
	held: { background: "#ffffff0a", glyph: "#ffffff" },
};
const CLOSING: ButtonLooks = {
	hovered: { background: "#c42b1c", glyph: "#ffffff" },
	held: { background: "#c42b1ce6", glyph: "#ffffffb3" },
};
const BUTTON_COUNT: int32 = 3;

export function windowButtonsWidth(h: HaroSurface): float64 {
	return h.titleBar().buttons == TitleButtons.None
		? 0 : BUTTON_COUNT * WINDOW_BUTTON_WIDTH;
}

function WindowButton(props: {
	haro: HaroSurface;
	command: AppCommand;
	glyph: Accessor<WindowGlyph>;
	looks: ButtonLooks;
	mounted?: (handle: ViewHandle) => void;
}): NeonNode {
	const [hovered, setHovered] = createSignal<boolean>(false);
	const [held, setHeld] = createSignal<boolean>(false);
	const look = (): ButtonLook => {
		if (hovered()) {
			return held() ? props.looks.held : props.looks.hovered;
		}
		return props.haro.window().active ? RESTING : WINDOW_INACTIVE;
	};
	return <Pressable style={{ width: WINDOW_BUTTON_WIDTH,
		height: WINDOW_BUTTON_HEIGHT, flexShrink: 0,
		alignItems: "center", justifyContent: "center",
		backgroundColor: look().background }}
		ref={(handle: ViewHandle): void => { props.mounted?.(handle); }}
		onHoverIn={(e: NeonEvent): void => { setHovered(true); }}
		onHoverOut={(e: NeonEvent): void => { setHovered(false); }}
		onPressIn={(e: NeonEvent): void => { setHeld(true); }}
		onPressOut={(e: NeonEvent): void => { setHeld(false); }}
		onPress={(e: NeonEvent): void => { props.haro.run(props.command); }}>
		<WindowIcon glyph={props.glyph()} color={look().glyph} />
	</Pressable>;
}

function ButtonRow(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	let maximize: ViewHandle | null = null;
	const place = (x: float64, y: float64, width: float64, height: float64): void => {
		h.run({ kind: AppCommandKind.PlaceMaximizeButton, x, y, width, height });
	};
	onCleanup((): void => { place(0, 0, 0, 0); });
	return <View style={{ flexDirection: "row", alignSelf: "flex-start",
		flexShrink: 0 }}
		onLayout={(e: NeonEvent): void => {
			const at = maximize?.getBoundingClientRect() ?? null;
			if (at !== null) { place(at.x, at.y, at.width, at.height); }
		}}>
		<WindowButton haro={h} looks={PLAIN}
			glyph={WindowGlyph.Minimize}
			command={{ kind: AppCommandKind.MinimizeWindow }} />
		<WindowButton haro={h} looks={PLAIN}
			glyph={h.titleBar().buttons == TitleButtons.Restore
				? WindowGlyph.Restore : WindowGlyph.Maximize}
			mounted={(handle: ViewHandle): void => { maximize = handle; }}
			command={{ kind: AppCommandKind.ToggleMaximizeWindow }} />
		<WindowButton haro={h} looks={CLOSING}
			glyph={WindowGlyph.Close}
			command={{ kind: AppCommandKind.CloseWindow }} />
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
