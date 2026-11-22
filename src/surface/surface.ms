import { Accessor } from "../../../neon/src/core/signal";
import { AppCommand } from "../command/command";
import { CellMetrics } from "../app/components/ui/cellText";
import { HostPane, HostTab } from "../workspace/hosted";
import { ClosePrompt, HostDialogView, NoticeView, TabRenameView } from "./dialog";
import { FrameView } from "./frame";
import { SidebarHost, ViewTheme } from "./sidebar";

export {
	SidebarAgent, SidebarPane, SidebarTab, SidebarSession, SidebarHost, ViewTheme,
	SIDEBAR_RAIL_WIDTH, counted, draggedSidebarCols, machineName, shownPath, sidebarPixels,
	sidebarRailed,
} from "./sidebar";
export { ProgramNeed, ProgramState } from "../vt/programStatus";

export { AppCommand, AppCommandKind, FontChange } from "../command/command";
export { HostId, HostPane, HostSession, HostTab } from "../workspace/hosted";
export { Axis, PaneId, SessionId, TabId } from "../workspace/tree";
export { Direction } from "../workspace/workspace";
export { CellMetrics, CellText } from "../app/components/ui/cellText";
export {
	ChromeCaption, ChromeClippedLine, ChromeClippedTitle, ChromeIcon, ChromeSmallIcon, ChromeText, ChromeTitle,
	ChromeStatusIcon, ChromeStatusText, iconSpan,
} from "../app/components/ui/chromeText";
export {
	ICON_AGENT, ICON_BRANCH, ICON_CHEVRON_DOWN, ICON_CHEVRON_RIGHT, ICON_CLOSE,
	ICON_MONITOR, ICON_PANEL_LEFT, ICON_PLUS, ICON_SERVER, ICON_SETTINGS, ICON_SPLIT_DOWN,
	ICON_SPLIT_RIGHT, ICON_TERMINAL, ICON_UNZOOM, ICON_ZOOM, SPINNER_FRAMES, StateMark, TabMark,
	AgentIcon,
} from "../app/components/ui/marks";
export { Line, Reply, Tone, replyToClose, visible, wrap } from "../input/paste";
export { modsOf } from "../keys/keys";
export {
	Box, DividerStyle, FrameLayoutView, FrameLine, FrameLook, FramePane,
	FrameView, Segment, TitleSpot, DEFAULT_FRAME_LOOK, dragStep, lineBox,
	paneBox, paneHeaderRows,
} from "./frame";
export { ClosePrompt, HostAsk, HostChoice, HostDialogView, NoticeView, TabRenameView, ShownLine, CLOSE_CANCEL, CLOSE_CONFIRM, dialogCols, fill } from "./dialog";
export { Button } from "../app/components/ui/button";
export { ModalLayer } from "../app/components/layout/modalLayer";
export {
	CHROME_BACKGROUND, CHROME_PANEL, CHROME_BORDER, CHROME_HAIRLINE, CHROME_SELECTED,
	CHROME_FOREGROUND, CHROME_MUTED, CHROME_STRONG, CHROME_ALERT, CHROME_BUSY, CHROME_DONE, CHROME_IDLE,
	CHROME_LIVE,
	BODY_STYLE, ButtonLook, CARD_RADIUS, DIALOG_BORDER, DIALOG_CARD, DIALOG_GAP,
	DIALOG_PADDING, DIALOG_WELL, DIM_STYLE, NOTICE_BACKGROUND,
	NOTICE_PADDING, NOTICE_RADIUS, NOTICE_STYLE, PRIMARY_BUTTON,
	SECONDARY_BUTTON, TITLE_STYLE,
} from "../app/theme";

export struct TitleStrip {
	height: float64;
	leading: float64;
}

export interface ViewStore {
	get: (key: string) => string | null;
	set: (key: string, value: string) => void;
}

export interface HaroSurface {
	store: ViewStore;
	titleBar: Accessor<TitleStrip>;
	hosts: Accessor<SidebarHost[]>;
	sidebarCols: Accessor<int32>;
	metrics: CellMetrics;
	theme: Accessor<ViewTheme>;
	frame: Accessor<FrameView>;
	closePrompt: Accessor<ClosePrompt>;
	hostDialog: Accessor<HostDialogView>;
	tabRename: Accessor<TabRenameView | null>;
	notice: (pane: HostPane) => NoticeView | null;
	paneBackground: (pane: HostPane) => string;
	run: (command: AppCommand) => void;
}
