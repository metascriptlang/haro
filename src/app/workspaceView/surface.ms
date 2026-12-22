import { platform } from "std/process";
import { accessor } from "../../../../neon/src/core/signal";
import { useAppState } from "../../../../neon/src/api/appState";
import { KeyEntry } from "../../input/bindings";
import { keyList } from "../../input/keymap";
import { AppCommand } from "../../command/command";
import { HostPane } from "../../workspace/hosted";
import { PaneContext } from "../../workspace/paneContext";
import {
	AgentFinderView,
	ClosePrompt,
	FrameView,
	HaroSurface,
	HostDialogView,
	NoticeView,
	ResumeView,
	TabRenameView,
	TitleStrip,
	ViewTheme,
	WindowView,
} from "../../surface/surface";
import { hexOf } from "../colorText";
import { frameLayoutView } from "../components/features/workspace/frameLayout";
import { closePrompt } from "../components/features/confirm/confirmModel";
import { hostDialogView } from "../components/features/hosts/hostDialogModel";
import { noticeView } from "../components/features/notice/noticeModel";
import { run } from "./commands";
import { WorkspaceView, paneAt } from "./view";

function frameView(this v: WorkspaceView): FrameView {
	return {
		host: v.shown(),
		layout: v.layout().frameLayoutView(),
		look: { ...v.look() },
		inset: v.inset(),
		spare: v.spare(),
	};
}

function agentFinderView(this v: WorkspaceView): AgentFinderView | null {
	const f = v.agentFinder.finding();
	return f === null ? null : { ...f };
}

function tabRenameView(this v: WorkspaceView): TabRenameView | null {
	const tab = v.tabRename();
	return tab === null ? null : { ...tab };
}

function resumeView(this v: WorkspaceView): ResumeView {
	const _changed = v.tabs();
	const resuming = v
		.shownHost()
		.contexts.filter((c: PaneContext): boolean => c.resumes != "");
	return {
		on: v.config().agentResume,
		sessions: resuming.length as int32,
	};
}

function viewTheme(this v: WorkspaceView): ViewTheme {
	const c = v.chrome();
	return {
		foreground: c.foreground,
		background: c.background,
		accent: c.accent,
		dim: c.dim,
	};
}

export function surface(this v: WorkspaceView): HaroSurface {
	const appState = useAppState();
	return {
		store: v.store,
		titleBar: accessor((): TitleStrip => {
			const _sized = v.layout();
			return v.host.titleBar();
		}),
		hosts: v.tabs,
		sidebarCols: accessor((): int32 => v.chrome().sidebarCols),
		sidebarLeft: accessor((): boolean => v.chrome().sidebarLeft),
		sidebarShown: v.sidebarShown,
		metrics: v.font.metrics,
		frame: accessor((): FrameView => v.frameView()),
		closePrompt: accessor((): ClosePrompt => v.confirm.closePrompt()),
		hostDialog: accessor((): HostDialogView => v.hostDialog.hostDialogView()),
		agentFinder: accessor((): AgentFinderView | null => v.agentFinderView()),
		tabRename: accessor((): TabRenameView | null => v.tabRenameView()),
		resume: accessor((): ResumeView => v.resumeView()),
		window: accessor(
			(): WindowView => ({
				platform,
				active: appState() == "active",
			}),
		),
		keys: accessor((): KeyEntry[] => keyList(v.config().keybinds)),
		notice: (at: HostPane): NoticeView | null =>
			v.paneAt(at)?.model.notice.noticeView() ?? null,
		paneBackground: (at: HostPane): string =>
			v.paneAt(at)?.model.background() ?? v.config().background.hexOf(),
		theme: accessor((): ViewTheme => v.viewTheme()),
		run: (command: AppCommand): void => {
			v.run(command);
		},
	};
}
