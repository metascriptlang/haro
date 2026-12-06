import { NeonNode } from "neon/src/render/hostTypes";
import { HaroSurface } from "./surface";
import { HaroLayout } from "../../src/surface/viewLayout";

export { HaroLayout, LayoutBorder } from "../../src/surface/viewLayout";
export { LinkClick, TerminalMenuProps } from "../../src/surface/frame";
export { ToastProps } from "../../src/surface/dialog";
export { NeonNode } from "neon/src/render/hostTypes";
export { View, Text, Pressable } from "neon/src/components/primitives";
export { Show, For } from "neon/src/macros/ui/flow";
export { createSignal, Accessor } from "neon/src/core/signal";
export { NeonEvent } from "neon/src/render/event";

export interface ViewProps {
	haro: HaroSurface;
	input?: string;
	popupId?: string;
}

export type HaroView = (props: ViewProps) => NeonNode;

export type HaroViews = Record<string, HaroView>;

export type LinkAnswer = "handled" | "pass";

export interface DefinedView<T> {
	render: HaroView;
	block: (id: string, props: T) => HaroLayout;
}

extern function hostOpenPopup(view: string, input: string): string from "haro.popup.open";
extern function hostClosePopup(id: string): void from "haro.popup.close";
export extern function notify(title: string, body: string): void from "haro.toast.post";
export extern function dismissToast(id: string): void from "haro.toast.dismiss";

export function openPopup(view: string, input: string = "{}"): string {
	return hostOpenPopup(view, input);
}

export function closePopup(id: string): void {
	hostClosePopup(id);
}

export function defineView<T>(name: string, component: (props: T) => NeonNode): DefinedView<T> {
	return {
		render: (context: ViewProps): NeonNode => {
			const props = JSON.parse<T>(context.input ?? "{}");
			if (!props.ok) { throw new Error(`${name}: invalid block props: ${props.error}`); }
			return component(props.value);
		},
		block: (id: string, props: T): HaroLayout => ({ kind: "block", id, view: name, input: JSON.stringify(props) }),
	};
}
