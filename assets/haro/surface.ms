import { Accessor, createSignal } from "neon/src/core/signal";
import { createMemo } from "neon/src/core/memo";
import { flush } from "neon/src/core/runtime";
import { AppCommand, AppCommandKind } from "../../src/command/command";
import { HostId, HostPane } from "../../src/workspace/hosted";
import { PaneId, SessionId, TabId } from "../../src/workspace/tree";
import { ClosePrompt, HostDialogView, NoticeView, TabRenameView } from "../../src/surface/dialog";
import { FrameView } from "../../src/surface/frame";
import { AgentFinderView } from "../../src/surface/finder";
import { SidebarHost, ViewTheme } from "../../src/surface/sidebar";
import { KeyEntry } from "../../src/input/bindings";
import {
	HaroSurface, ResumeView, SettingsView, SurfaceMetrics, SurfaceValue, TitleStrip, ViewStore, WindowView,
} from "../../src/surface/contract";

export { AppCommand, AppCommandKind } from "../../src/command/command";
export { HostId, HostPane } from "../../src/workspace/hosted";
export { PaneId } from "../../src/workspace/tree";
export { ClosePrompt, HostDialogView, NoticeView, TabRenameView } from "../../src/surface/dialog";
export { FrameView } from "../../src/surface/frame";
export { AgentFinderView } from "../../src/surface/finder";
export {
	SidebarAgent, SidebarHost, SidebarPane, SidebarSession, SidebarTab, ViewTheme,
} from "../../src/surface/sidebar";
export {
	CellMetrics, CursorLook, HaroSurface, SettingsView, TitleButtons, TitleStrip, ViewStore, WindowView,
} from "../../src/surface/contract";
export { KeyEntry } from "../../src/input/bindings";

extern function hostRead(name: string, arg: string): string from "haro.read";
extern function hostPaneText(pane: string): Promise<string> from "haro.paneText";
extern function hostRun(command: string): void from "haro.run";
extern function hostStore(key: string, value: string): void from "haro.store";
extern function hostOpenInbox(view: string): int32 from "haro.openInbox";
extern function hostNextCommand(inbox: int32): Promise<string> from "haro.nextCommand";
extern function hostCloseInbox(inbox: int32): void from "haro.closeInbox";

export function openInbox(view: string): int32 { return hostOpenInbox(view); }

export async function nextCommand(inbox: int32): Promise<string> { return await hostNextCommand(inbox); }

export function closeInbox(inbox: int32): void { hostCloseInbox(inbox); }

const [version, setVersion] = createSignal<int32>(0);

export function haroChanged(): void {
	setVersion(version() + 1);
	flush();
}

function valueIn<T>(name: string, text: string): T {
	const read = JSON.parse<SurfaceValue<T>>(text);
	if (!read.ok) { throw new Error(`haro surface: ${name} did not decode: ${read.error}`); }
	return read.value.value;
}

function decoded<T>(name: string, arg: string): T { return valueIn<T>(name, hostRead(name, arg)); }

function live<T>(name: string): Accessor<T> {
	return createMemo((): T => {
		version();
		return decoded<T>(name, "");
	});
}

const store: ViewStore = {
	get: (key: string): string | null => decoded<string | null>("store", key),
	set: (key: string, value: string): void => { hostStore(key, value); },
};

export function haroSurface(): HaroSurface {
	const metrics = live<SurfaceMetrics>("metrics");
	return {
		store: store,
		titleBar: live<TitleStrip>("titleBar"),
		hosts: live<SidebarHost[]>("hosts"),
		sidebarCols: live<int32>("sidebarCols"),
		sidebarShown: live<boolean>("sidebarShown"),
		sidebarLeft: live<boolean>("sidebarLeft"),
		metrics: {
			fontSize: createMemo((): number => metrics().fontSize),
			fontFamily: createMemo((): string => metrics().fontFamily),
			cellWidth: createMemo((): number => metrics().cellWidth),
			rowHeight: createMemo((): number => metrics().rowHeight),
		},
		theme: live<ViewTheme>("theme"),
		frame: live<FrameView>("frame"),
		closePrompt: live<ClosePrompt>("closePrompt"),
		hostDialog: live<HostDialogView>("hostDialog"),
		tabRename: live<TabRenameView | null>("tabRename"),
		agentFinder: live<AgentFinderView | null>("agentFinder"),
		resume: live<ResumeView>("resume"),
		window: live<WindowView>("window"),
		keys: live<KeyEntry[]>("keys"),
		settings: live<SettingsView>("settings"),
		notice: (pane: HostPane): NoticeView | null => {
			version();
			return decoded<NoticeView | null>("notice", JSON.stringify(pane));
		},
		paneBackground: (pane: HostPane): string => {
			version();
			return decoded<string>("paneBackground", JSON.stringify(pane));
		},
		paneText: async (pane: HostPane): Promise<string | null> =>
			valueIn<string | null>("paneText", await hostPaneText(JSON.stringify(pane))),
		run: (command: AppCommand): void => { hostRun(JSON.stringify(command)); },
	};
}
