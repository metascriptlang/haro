import { readFile } from "std/fs";
import { cwd } from "std/process";
import { KeyMod } from "../keys/keys";
import { chordNamed, snakeCase } from "./keySyntax";

export enum Action {
	SendText,
	CloseWindow,
	Copy,
	Paste,
	SelectAll,
	ClearScrollback,
	LineUp,
	LineDown,
	PageUp,
	PageDown,
	Top,
	Bottom,
	PromptUp,
	PromptDown,
	IncreaseFontSize,
	DecreaseFontSize,
	ResetFontSize,
	OpenConfig,
	ReloadConfig,
	SplitRight,
	SplitDown,
	SplitLeft,
	SplitUp,
	ClosePane,
	FocusPaneLeft,
	FocusPaneRight,
	FocusPaneUp,
	FocusPaneDown,
	FocusPanePrevious,
	FocusPaneNext,
	ResizePaneLeft,
	ResizePaneRight,
	ResizePaneUp,
	ResizePaneDown,
	TogglePaneZoom,
	NewTab,
	CloseTab,
	PreviousTab,
	NextTab,
	GotoTab1,
	GotoTab2,
	GotoTab3,
	GotoTab4,
	GotoTab5,
	GotoTab6,
	GotoTab7,
	GotoTab8,
	GotoTab9,
	MoveTabLeft,
	MoveTabRight,
	RenameTab,
	ToggleSidebar,
	NewTabOnHost,
	AddRemoteHost,
	RemoveRemoteHost,
	FindAgent,
	FocusNextDoneAgent,
	ViewCommand,
}

struct Named {
	name: string;
	action: Action;
}

const NAMED: Vec<Named> = [
	{ name: "close_window", action: Action.CloseWindow },
	{ name: "copy", action: Action.Copy },
	{ name: "paste", action: Action.Paste },
	{ name: "select_all", action: Action.SelectAll },
	{ name: "clear_scrollback", action: Action.ClearScrollback },
	{ name: "scroll_line_up", action: Action.LineUp },
	{ name: "scroll_line_down", action: Action.LineDown },
	{ name: "scroll_page_up", action: Action.PageUp },
	{ name: "scroll_page_down", action: Action.PageDown },
	{ name: "scroll_to_top", action: Action.Top },
	{ name: "scroll_to_bottom", action: Action.Bottom },
	{ name: "prompt_up", action: Action.PromptUp },
	{ name: "prompt_down", action: Action.PromptDown },
	{ name: "increase_font_size", action: Action.IncreaseFontSize },
	{ name: "decrease_font_size", action: Action.DecreaseFontSize },
	{ name: "reset_font_size", action: Action.ResetFontSize },
	{ name: "open_config", action: Action.OpenConfig },
	{ name: "reload_config", action: Action.ReloadConfig },
	{ name: "split_right", action: Action.SplitRight },
	{ name: "split_down", action: Action.SplitDown },
	{ name: "split_left", action: Action.SplitLeft },
	{ name: "split_up", action: Action.SplitUp },
	{ name: "close_pane", action: Action.ClosePane },
	{ name: "focus_pane_left", action: Action.FocusPaneLeft },
	{ name: "focus_pane_right", action: Action.FocusPaneRight },
	{ name: "focus_pane_up", action: Action.FocusPaneUp },
	{ name: "focus_pane_down", action: Action.FocusPaneDown },
	{ name: "focus_pane_previous", action: Action.FocusPanePrevious },
	{ name: "focus_pane_next", action: Action.FocusPaneNext },
	{ name: "resize_pane_left", action: Action.ResizePaneLeft },
	{ name: "resize_pane_right", action: Action.ResizePaneRight },
	{ name: "resize_pane_up", action: Action.ResizePaneUp },
	{ name: "resize_pane_down", action: Action.ResizePaneDown },
	{ name: "toggle_pane_zoom", action: Action.TogglePaneZoom },
	{ name: "new_tab", action: Action.NewTab },
	{ name: "close_tab", action: Action.CloseTab },
	{ name: "previous_tab", action: Action.PreviousTab },
	{ name: "next_tab", action: Action.NextTab },
	{ name: "goto_tab_1", action: Action.GotoTab1 },
	{ name: "goto_tab_2", action: Action.GotoTab2 },
	{ name: "goto_tab_3", action: Action.GotoTab3 },
	{ name: "goto_tab_4", action: Action.GotoTab4 },
	{ name: "goto_tab_5", action: Action.GotoTab5 },
	{ name: "goto_tab_6", action: Action.GotoTab6 },
	{ name: "goto_tab_7", action: Action.GotoTab7 },
	{ name: "goto_tab_8", action: Action.GotoTab8 },
	{ name: "goto_tab_9", action: Action.GotoTab9 },
	{ name: "move_tab_left", action: Action.MoveTabLeft },
	{ name: "move_tab_right", action: Action.MoveTabRight },
	{ name: "rename_tab", action: Action.RenameTab },
	{ name: "toggle_sidebar", action: Action.ToggleSidebar },
	{ name: "new_tab_on_host", action: Action.NewTabOnHost },
	{ name: "add_remote_host", action: Action.AddRemoteHost },
	{ name: "remove_remote_host", action: Action.RemoveRemoteHost },
	{ name: "find_agent", action: Action.FindAgent },
	{ name: "focus_next_done_agent", action: Action.FocusNextDoneAgent },
];

export function actionNamed(name: string): Action | null {
	for (const n of NAMED) {
		if (n.name == name) { return n.action; }
	}
	return null;
}

export function actionNames(): string {
	return NAMED.map((n: Named): string => n.name).join(", ");
}

export function actionName(action: Action): string {
	const named = NAMED.find((n: Named): boolean => n.action == action);
	return named !== undefined ? named.name : snakeCase(action.toString());
}

export enum Screen {
	Any,
	Alternate,
	Primary,
}

export struct Keybind {
	code: string;
	mods: BitSet<KeyMod>;
	text: string;
	action: Action;
	screen: Screen;
}

export function keybind(
	keys: string,
	text: string,
	action: Action,
	screen: Screen,
): Result<Keybind, string> {
	const chord = try chordNamed(keys);
	return Result.ok({
		code: chord.code,
		mods: chord.mods,
		text: text,
		action: action,
		screen: screen,
	});
}

export struct KeyEntry {
	section: string;
	keys: string;
	action: string;
	text: string;
	screen: string;
}

test "the Keybind.action union of the published api names the same actions as the bindings table" {
	const api = readFile(`${cwd()}/assets/haro/index.ms`);
	assert api.ok;
	const text = api.ok ? api.value : "";
	const from = text.indexOf("action?:");
	const to = text.indexOf(";", from);
	const union = text
		.slice(from, to)
		.split("\n")
		.map((l: string): string => l.trim())
		.filter((l: string): boolean => l.startsWith('| "'))
		.map((l: string): string => l.slice(3, l.length - 1));
	assert union.slice().sort().join(", ") ==
		actionNames()
			.split(", ")
			.sort()
			.join(", "), `${union.join(", ")} != ${actionNames()}`;
}
