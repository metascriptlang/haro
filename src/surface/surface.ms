import { Accessor } from "../../../neon/src/core/signal";
import { AppCommand } from "../command/command";
import { CellMetrics } from "../app/components/ui/cellText";
import { HostPane } from "../workspace/hosted";
import { ClosePrompt, HostDialogView, NoticeView } from "./dialog";
import { FrameView } from "./frame";
import { SidebarHost, ViewTheme } from "./sidebar";

export { SidebarPane, SidebarTab, SidebarHost, ViewTheme } from "./sidebar";

export { AppCommand, AppCommandKind, FontChange } from "../command/command";
export { HostId, HostPane, HostTab } from "../workspace/hosted";
export { Axis, PaneId, TabId } from "../workspace/tree";
export { Direction } from "../workspace/workspace";
export { CellMetrics, CellText } from "../app/components/ui/cellText";
export { Line, Reply, Tone, replyToClose, visible, wrap } from "../input/paste";
export { modsOf } from "../keys/keys";
export {
	Box, DividerStyle, FrameLayoutView, FrameLine, FrameLook, FramePane,
	FrameView, Segment, TitleSpot, DEFAULT_FRAME_LOOK, dragStep, lineBox, paneBox,
} from "./frame";
export { ClosePrompt, HostAsk, HostChoice, HostDialogView, NoticeView, ShownLine, CLOSE_CANCEL, CLOSE_CONFIRM, dialogCols, fill } from "./dialog";
export { Button } from "../app/components/ui/button";
export { ModalLayer } from "../app/components/layout/modalLayer";
export {
	BODY_STYLE, ButtonLook, DIALOG_BORDER, DIALOG_CARD, DIALOG_GAP,
	DIALOG_PADDING, DIALOG_WELL, DIM_STYLE, NOTICE_BACKGROUND,
	NOTICE_PADDING, NOTICE_RADIUS, NOTICE_STYLE, PRIMARY_BUTTON,
	SECONDARY_BUTTON, TITLE_STYLE,
} from "../app/theme";

export interface HaroSurface {
	hosts: Accessor<SidebarHost[]>;
	sidebarCols: Accessor<int32>;
	metrics: CellMetrics;
	theme: Accessor<ViewTheme>;
	frame: Accessor<FrameView>;
	closePrompt: Accessor<ClosePrompt>;
	hostDialog: Accessor<HostDialogView>;
	notice: (pane: HostPane) => NoticeView | null;
	run: (command: AppCommand) => void;
}
