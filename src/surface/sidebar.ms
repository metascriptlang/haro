import { ProgramNeed, ProgramState } from "../vt/programStatus";
import { Range } from "../select/select";

export struct SidebarAgent {
	id: string;
	pane: int32;
	session: int32;
	sessionName: string;
	repo: string;
	title: string;
	app: string;
	state: ProgramState;
	need: ProgramNeed;
	progress: int32;
	message: string;
	focused: boolean;
	tab: int32;
}

export struct SidebarPane {
	id: int32;
	title: string;
	cwd: string;
	branch: string;
	focused: boolean;
	badge: string;
	program: string;
	argv: string[];
	resumes: string;
	zoomed: boolean;
	scroll: PaneScroll | null;
	selection: Range | null;
}

export struct PaneScroll {
	total: int32;
	offset: int32;
	len: int32;
	fromBottom: int32;
}

export struct SidebarTab {
	id: int32;
	session: int32;
	title: string;
	active: boolean;
	attention: boolean;
	zoomed: boolean;
	panes: SidebarPane[];
}

export struct SidebarSession {
	id: int32;
	name: string;
	named: boolean;
	cwd: string;
	detail: string;
	upstream: string;
	ahead: int32;
	behind: int32;
	syncing: boolean;
	active: boolean;
	tabs: SidebarTab[];
}

export struct SidebarHost {
	id: int32;
	label: string;
	state: string;
	latency: string;
	reason: string;
	header: boolean;
	shown: boolean;
	live: boolean;
	sessions: SidebarSession[];
	agents: SidebarAgent[];
	metadataError: string;
	tabs: SidebarTab[];
	home: string;
}

export function machineName(h: SidebarHost): string {
	return h.id == 0 ? "This computer" : h.label;
}

export function shownPath(path: string, home: string): string {
	if (home == "" || !path.startsWith(home)) { return path; }
	const rest = path.slice(home.length);
	return rest == "" || rest.startsWith("/") || rest.startsWith("\\") ? `~${rest}` : path;
}

test "a path under its machine's home shows as ~, others in full" {
	assert shownPath("/Users/me/metascript", "/Users/me") == "~/metascript";
	assert shownPath("/Users/me", "/Users/me") == "~";
	assert shownPath("/Users/meo/src", "/Users/me") == "/Users/meo/src";
	assert shownPath("/home/me/src", "") == "/home/me/src";
	assert shownPath("C:\\Users\\le\\src", "C:\\Users\\le") == "~\\src";
}

export const SIDEBAR_RAIL_WIDTH: float64 = 52;
const SIDEBAR_RAIL_BELOW: float64 = 160;

export function sidebarRailed(cols: int32, cellWidth: float64): boolean {
	return cols * cellWidth < SIDEBAR_RAIL_BELOW;
}

export function sidebarPixels(cols: int32, cellWidth: float64): float64 {
	return sidebarRailed(cols, cellWidth) ? SIDEBAR_RAIL_WIDTH : cols * cellWidth;
}

const SIDEBAR_COLS_UNMEASURED: int32 = 22;

export function narrowestFullCols(cellWidth: float64): int32 {
	return cellWidth <= 0
		? SIDEBAR_COLS_UNMEASURED
		: Math.ceil(SIDEBAR_RAIL_BELOW / cellWidth) as int32;
}

export function draggedSidebarCols(width: float64, cellWidth: float64): int32 {
	return cellWidth <= 0 ? 1 : Math.max(Math.round(width / cellWidth), 1) as int32;
}

test "a sidebar narrower than the rail threshold draws the rail at its own width" {
	assert !sidebarRailed(20, 8) && sidebarPixels(20, 8) == 160;
	assert sidebarRailed(19, 8) && sidebarPixels(19, 8) == SIDEBAR_RAIL_WIDTH;
	assert sidebarPixels(1, 8) == SIDEBAR_RAIL_WIDTH;
}

test "the narrowest full sidebar is the fewest cells that stay above the rail threshold" {
	for (const cell of [7.0, 7.8, 8.0, 8.7, 9.6, 13.0]) {
		const cols = narrowestFullCols(cell);
		assert !sidebarRailed(cols, cell) && sidebarRailed(cols - 1, cell),
			`${cell}: ${cols}`;
	}
	assert narrowestFullCols(0) == SIDEBAR_COLS_UNMEASURED;
}

test "a dragged sidebar width rounds to whole cells and keeps at least one" {
	assert draggedSidebarCols(163, 8) == 20 && draggedSidebarCols(165, 8) == 21;
	assert draggedSidebarCols(-40, 8) == 1 && draggedSidebarCols(80, 0) == 1;
}

export function counted(n: int32, one: string, many: string): string {
	return `${n} ${n == 1 ? one : many}`;
}

export struct ViewTheme {
	foreground: string;
	background: string;
	accent: string;
	dim: string;
}
