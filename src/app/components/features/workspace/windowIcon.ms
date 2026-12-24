import { Accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";

export enum WindowGlyph {
	Minimize,
	Maximize,
	Restore,
	Close,
}

when (windows) {
	import { ChromeWindowIcon } from "../../ui/chromeText";

	// The code points of the system's icon font, the same in Segoe Fluent Icons
	// and in Segoe MDL2 Assets.
	function codePoint(glyph: WindowGlyph): string {
		return match (glyph) {
			WindowGlyph.Minimize => "\ue921",
			WindowGlyph.Maximize => "\ue922",
			WindowGlyph.Restore => "\ue923",
			WindowGlyph.Close => "\ue8bb",
		};
	}

	export function WindowIcon(props: {
		glyph: Accessor<WindowGlyph>;
		color: Accessor<string>;
	}): NeonNode {
		return <ChromeWindowIcon icon={codePoint(props.glyph())}
			color={props.color()} />;
	}
} else {
	import { Show } from "../../../../../../neon/src/macros/ui/flow";
	import { View } from "../../../../../../neon/src/components/primitives";
	import { ChromeIcon, WINDOW_ICON_SIZE } from "../../ui/chromeText";
	import { ICON_CLOSE } from "../../ui/marks";

	const BEHIND: float64 = 2;

	function Outline(props: {
		at: float64;
		size: float64;
		color: Accessor<string>;
	}): NeonNode {
		return <View style={{ position: "absolute", left: props.at,
			top: WINDOW_ICON_SIZE - props.size - props.at,
			width: props.size, height: props.size,
			borderWidth: 1, borderColor: props.color() }} />;
	}

	export function WindowIcon(props: {
		glyph: Accessor<WindowGlyph>;
		color: Accessor<string>;
	}): NeonNode {
		const shows = (glyph: WindowGlyph): boolean => props.glyph() == glyph;
		return <Show when={!shows(WindowGlyph.Close)}
			fallback={<ChromeIcon icon={ICON_CLOSE} color={props.color()} />}>
			<View style={{ width: WINDOW_ICON_SIZE, height: WINDOW_ICON_SIZE,
				justifyContent: "center" }}>
				<Show when={shows(WindowGlyph.Minimize)}>
					<View style={{ height: 1, backgroundColor: props.color() }} />
				</Show>
				<Show when={shows(WindowGlyph.Maximize)}>
					<Outline at={0} size={WINDOW_ICON_SIZE} color={props.color()} />
				</Show>
				<Show when={shows(WindowGlyph.Restore)}>
					<Outline at={BEHIND} size={WINDOW_ICON_SIZE - BEHIND}
						color={props.color()} />
					<Outline at={0} size={WINDOW_ICON_SIZE - BEHIND}
						color={props.color()} />
				</Show>
			</View>
		</Show>;
	}
}
