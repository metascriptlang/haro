import { NeonNode } from "neon/src/render/hostTypes";
import { HaroSurface } from "./surface";

export { NeonNode } from "neon/src/render/hostTypes";
export { View, Text, Pressable } from "neon/src/components/primitives";
export { Show, For } from "neon/src/macros/ui/flow";
export { createSignal, Accessor } from "neon/src/core/signal";
export { NeonEvent } from "neon/src/render/event";

export interface ViewProps {
	haro: HaroSurface;
	nextCommand: () => Promise<string>;
}

export type HaroView = (props: ViewProps) => NeonNode;

export interface HaroViews {
	brand?: HaroView;
	topBar?: HaroView;
	sidebar?: HaroView;
	statusBar?: HaroView;
}
