import { NeonNode } from "neon/src/render/hostTypes";
import { HaroSurface } from "./surface";

export { HaroLayout, LayoutBorder } from "../../src/surface/viewLayout";
export { NeonNode } from "neon/src/render/hostTypes";
export { View, Text, Pressable } from "neon/src/components/primitives";
export { Show, For } from "neon/src/macros/ui/flow";
export { createSignal, Accessor } from "neon/src/core/signal";
export { NeonEvent } from "neon/src/render/event";

export interface ViewProps {
	haro: HaroSurface;
}

export type HaroView = (props: ViewProps) => NeonNode;

export type HaroViews = Record<string, HaroView>;
