import { Rgb, SCROLLBACK_LINES } from "../vt/vt";
import { Keybind } from "../input/bindings";
import { PARTICLE_DENSITY } from "../term/dust";
import { OptionAsAlt } from "../keys/keys";
import { Predicting } from "../controller/predict";
import { DividerCells } from "../workspace/tree";

export enum StartKind {
	Inherit,
	Home,
	Path,
}

export struct StartDir = match (kind: StartKind) {
	StartKind.Inherit => {},
	StartKind.Home => {},
	StartKind.Path => { path: string },
};

export function `==`(this a: StartDir, b: StartDir): boolean {
	if (a.kind == StartKind.Path && b.kind == StartKind.Path) { return a.path == b.path; }
	return a.kind == b.kind;
}

export enum DividerStyle {
	Cell,
	Line,
}

export enum PaneTitle {
	Border,
	None,
}

export enum SidebarSide {
	Left,
	Right,
}

export enum PaneCwd {
	Focused,
	Start,
}

export struct RemoteHost {
	label: string;
	address: string;
}

export struct CursorEffects {
	glitch: boolean;
	trail: boolean;
	dust: float64;
}

export struct Config {
	fontFamily: Vec<string>;
	fontSize: float64;
	padding: float64;
	command: string;
	shellIntegration: boolean;
	copyOnSelect: boolean;
	cursor: CursorEffects;
	workingDirectory: StartDir | null;
	scrollback: int64;
	foreground: Rgb;
	background: Rgb;
	palette: Vec<Rgb>;
	keybinds: Vec<Keybind>;
	optionAsAlt: OptionAsAlt;
	dividerStyle: DividerStyle;
	dividerColor: Rgb | null;
	focusedDividerColor: Rgb | null;
	paneGap: float64;
	paneTitle: PaneTitle;
	paneResizeStep: int64;
	sidebarPosition: SidebarSide;
	sidebarVisible: boolean;
	sidebarWidth: int64 | null;
	confirmClose: boolean;
	agentResume: boolean;
	agentSound: boolean;
	agentSoundFile: string | null;
	newPaneCwd: PaneCwd;
	serverTailnet: boolean;
	serverTailnetPort: int32;
	remoteHosts: Vec<RemoteHost>;
	remotePrediction: Predicting;
}

const POINTS_PER_INCH: float64 = 72;
export const MIN_FONT_SIZE: float64 = 1;
export const MAX_FONT_SIZE: float64 = 255;
const PANE_RESIZE_STEP: int64 = 10;
export const MAX_SIDEBAR_WIDTH: int64 = 200;
const SERVER_TAILNET_PORT: int32 = 7681;

when (windows) {
	import { defaultCommand } from "../pty/childEnv";

	function defaultShell(): string {
		return defaultCommand();
	}
} else when (macos) {
	function defaultShell(): string {
		return "${SHELL:-/bin/zsh} -l";
	}
} else {
	function defaultShell(): string {
		return "${SHELL:-/bin/sh}";
	}
}

when (macos) {
	const SCREEN_DPI: float64 = 72;
	const DEFAULT_FONT_SIZE: float64 = 13;
} else {
	const SCREEN_DPI: float64 = 96;
	const DEFAULT_FONT_SIZE: float64 = 10.5;
}

export function defaults(): Config {
	return {
		fontFamily: [],
		fontSize: DEFAULT_FONT_SIZE,
		padding: 0,
		command: defaultShell(),
		shellIntegration: true,
		copyOnSelect: false,
		cursor: { glitch: true, trail: true, dust: PARTICLE_DENSITY },
		workingDirectory: null,
		scrollback: SCROLLBACK_LINES,
		foreground: { r: 191, g: 198, b: 208 },
		background: { r: 23, g: 25, b: 29 },
		palette: [],
		keybinds: [],
		optionAsAlt: OptionAsAlt.Neither,
		dividerStyle: DividerStyle.Cell,
		dividerColor: null,
		focusedDividerColor: null,
		paneGap: 0,
		paneTitle: PaneTitle.Border,
		paneResizeStep: PANE_RESIZE_STEP,
		sidebarPosition: SidebarSide.Left,
		sidebarVisible: true,
		sidebarWidth: null,
		confirmClose: true,
		agentResume: true,
		agentSound: true,
		agentSoundFile: null,
		newPaneCwd: PaneCwd.Focused,
		serverTailnet: false,
		serverTailnetPort: SERVER_TAILNET_PORT,
		remoteHosts: [],
		remotePrediction: Predicting.Auto,
	};
}

export function startDirectory(this c: Config, probableCli: boolean, home: string): string | null {
	const dir = c.workingDirectory;
	if (dir === null) { return probableCli ? null : home; }
	return match (dir.kind) {
		StartKind.Inherit => null,
		StartKind.Home => home,
		StartKind.Path => dir.path.startsWith("~/") ? `${home}${dir.path.slice(1)}` : dir.path,
	};
}

const PANE_HEADER_ROWS: int32 = 2;

export function dividerCellsOf(c: Config): DividerCells {
	if (c.dividerStyle == DividerStyle.Line) { return { cols: 0, rows: 0 }; }
	return { cols: 1, rows: c.paneTitle == PaneTitle.Border ? PANE_HEADER_ROWS : 1 };
}

export function pxOf(points: float64): float64 {
	return points * SCREEN_DPI / POINTS_PER_INCH;
}

export function fontPx(this c: Config): float64 {
	return pxOf(c.fontSize);
}

export function steppedFont(points: float64, by: float64): float64 {
	return Math.min(MAX_FONT_SIZE, Math.max(MIN_FONT_SIZE, points + by));
}

test "a font size steps by the given points and stays within the sizes a config may name" {
	assert steppedFont(14, 1) == 15;
	assert steppedFont(10.5, -1) == 9.5;
	assert steppedFont(MIN_FONT_SIZE, -1) == MIN_FONT_SIZE;
	assert steppedFont(MAX_FONT_SIZE, 1) == MAX_FONT_SIZE;
	assert pxOf(DEFAULT_FONT_SIZE) == defaults().fontPx();
}

test "the shell starts at home unless Haro was probably started from a command line" {
	const c = defaults();
	assert c.startDirectory(false, "/Users/me") == "/Users/me";
	assert c.startDirectory(true, "/Users/me") === null;
}

test "start directories are equal by kind and, for a path, by path" {
	const home: StartDir = { kind: StartKind.Home };
	const inherit: StartDir = { kind: StartKind.Inherit };
	const here: StartDir = { kind: StartKind.Path, path: "/a" };
	const same: StartDir = { kind: StartKind.Path, path: "/a" };
	const other: StartDir = { kind: StartKind.Path, path: "/b" };
	assert here == same;
	assert here != other;
	assert home != here;
	assert home != inherit;
	assert home == home;
}
