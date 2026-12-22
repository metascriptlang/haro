import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import {
	Config,
	MAX_SIDEBAR_WIDTH,
	SidebarSide,
} from "../../../../config/config";

export interface SidebarModel {
	shown: Accessor<boolean>;
	left: Accessor<boolean>;
	cols: Accessor<int32>;
	setToggled: Setter<boolean | null>;
	setDragged: Setter<int32 | null>;
}

export function open(
	this typeof SidebarModel,
	config: Accessor<Config>,
): SidebarModel {
	const [toggled, setToggled] = createSignal<boolean | null>(null);
	const [dragged, setDragged] = createSignal<int32 | null>(null);
	return {
		shown: createMemo<boolean>(
			(): boolean => toggled() ?? config().sidebarVisible,
		),
		left: createMemo<boolean>(
			(): boolean => config().sidebarPosition == SidebarSide.Left,
		),
		cols: createMemo<int32>(
			(): int32 => dragged() ?? (config().sidebarWidth as int32),
		),
		setToggled,
		setDragged,
	};
}

export function toggle(this s: SidebarModel): void {
	s.setToggled(!s.shown());
}

export function dragTo(this s: SidebarModel, cols: int32): boolean {
	const fitted = Math.min(Math.max(cols, 1), MAX_SIDEBAR_WIDTH as int32);
	if (fitted == s.cols()) { return false; }
	s.setDragged(fitted);
	return true;
}

export function configChanged(
	this s: SidebarModel,
	was: Config,
	now: Config,
): void {
	s.setToggled(null);
	if (was.sidebarWidth != now.sidebarWidth) { s.setDragged(null); }
}
