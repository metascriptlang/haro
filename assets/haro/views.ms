import { NeonNode } from "neon/src/render/hostTypes";
import { HaroSurface } from "./surface";
import { HaroLayout } from "../../src/surface/viewLayout";
import { OverlayAt, OverlayRequest } from "../../src/surface/dialog";

export { HaroLayout, LayoutBorder } from "../../src/surface/viewLayout";
export { LinkClick, TerminalMenuProps } from "../../src/surface/frame";
export { OverlayAt, ToastProps } from "../../src/surface/dialog";
export { NeonNode } from "neon/src/render/hostTypes";
export { View, Text, Pressable, ScrollView } from "neon/src/components/primitives";
export { Show, For, ForKeyedBy } from "neon/src/macros/ui/flow";
export { createSignal, Accessor } from "neon/src/core/signal";
export { NeonEvent } from "neon/src/render/event";
export { AgentIcon, AgentStatus } from "../../src/app/components/ui/marks";
export { ChromeCaption, ChromeText } from "../../src/app/components/ui/chromeText";
export { CHROME_FOREGROUND, CHROME_MUTED, CHROME_SELECTED, CHROME_STRONG } from "../../src/app/theme";
export { ProgramState } from "../../src/vt/programStatus";
export {
	AGENT_ROW_HEIGHT, AgentsSection, CAPTION_SIZE, INSET, IconColumn, RowKind, RowRole, SectionLabel,
	SidebarRow, TEXT_SIZE, agentRowsOf, duration,
} from "../../src/app/components/features/sidebar/agentsSection";
export { CHROME_ALERT } from "../../src/app/theme";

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

export type OverlayKind = "dialog" | "popup";

export interface OverlaySpec {
	view: string;
	input?: string;
	kind?: OverlayKind;
	modal?: boolean;
	frame?: "none";
	width?: number;
	height?: number;
	at?: OverlayAt;
}

extern function hostOpenOverlay(request: string): string from "haro.overlay.open";
extern function hostCloseOverlay(id: string): void from "haro.overlay.close";
export extern function notify(title: string, body: string): void from "haro.toast.post";
export extern function dismissToast(id: string): void from "haro.toast.dismiss";

export function openOverlay(spec: OverlaySpec): string {
	const request: OverlayRequest = {
		view: spec.view, input: spec.input ?? "{}", kind: spec.kind ?? "dialog",
		modal: spec.modal ?? false, framed: spec.frame !== "none",
		width: spec.width ?? 420, height: spec.height ?? 0.85, at: spec.at ?? null,
	};
	return hostOpenOverlay(JSON.stringify(request));
}

export function closeOverlay(id: string): void {
	hostCloseOverlay(id);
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
