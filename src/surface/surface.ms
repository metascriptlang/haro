import { Accessor } from "../../../neon/src/core/signal";
import { AppCommand } from "../command/command";
import { CellMetrics } from "../app/components/ui/cellText";

export { AppCommand, AppCommandKind, FontChange } from "../command/command";
export { HostId, HostPane, HostTab } from "../workspace/hosted";
export { Axis, PaneId, TabId } from "../workspace/tree";
export { Direction } from "../workspace/workspace";
export { CellMetrics, CellText } from "../app/components/ui/cellText";
export { visible } from "../input/paste";

export struct SidebarPane {
	id: int32;
	title: string;
	cwd: string;
	focused: boolean;
	badge: string;
}

export struct SidebarTab {
	id: int32;
	title: string;
	active: boolean;
	attention: boolean;
	panes: SidebarPane[];
}

export struct SidebarHost {
	id: int32;
	label: string;
	state: string;
	latency: string;
	reason: string;
	header: boolean;
	live: boolean;
	tabs: SidebarTab[];
}

export struct ViewTheme {
	foreground: string;
	background: string;
	accent: string;
	dim: string;
}

export interface HaroSurface {
	hosts: Accessor<SidebarHost[]>;
	sidebarCols: Accessor<int32>;
	metrics: CellMetrics;
	theme: Accessor<ViewTheme>;
	run: (command: AppCommand) => void;
}
