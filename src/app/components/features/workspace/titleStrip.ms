import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import { AppCommandKind, HaroSurface } from "../../../../surface/surface";

export const DOUBLE_CLICK_MS: float64 = 400;
const DOUBLE_CLICK_SLOP: float64 = 4;

interface StripPress {
	down: (e: NeonEvent) => void;
	up: (e: NeonEvent) => void;
}

export function stripPress(h: HaroSurface): StripPress {
	let lastAt: float64 = -DOUBLE_CLICK_MS - 1;
	let lastX: float64 = 0;
	let lastY: float64 = 0;
	let second = false;
	const near = (e: NeonEvent): boolean =>
		Math.abs(e.x - lastX) <= DOUBLE_CLICK_SLOP &&
		Math.abs(e.y - lastY) <= DOUBLE_CLICK_SLOP;
	return {
		down: (e: NeonEvent): void => {
			if (e.button != 1) { return; }
			const now = Date.now();
			const elapsed = now - lastAt;
			second = elapsed >= 0 && elapsed <= DOUBLE_CLICK_MS && near(e);
			lastX = e.x;
			lastY = e.y;
			if (second) {
				lastAt = -DOUBLE_CLICK_MS - 1;
				return;
			}
			lastAt = now;
			h.run({ kind: AppCommandKind.StartWindowDrag });
		},
		up: (e: NeonEvent): void => {
			if (!second) { return; }
			second = false;
			if (!near(e)) { return; }
			h.run({ kind: AppCommandKind.TitleBarDoubleClick });
		},
	};
}

export function WindowDragArea(props: { haro: HaroSurface }): NeonNode {
	const strip = stripPress(props.haro);
	return <View style={{ flexGrow: 1, alignSelf: "stretch" }}
		onPointerDown={strip.down} onPointerUp={strip.up} />;
}
