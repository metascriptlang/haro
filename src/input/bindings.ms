import { readFile } from "std/fs";
import { cwd } from "std/process";
import { KeyMod, NO_MODS, modSet, modsMask } from "../keys/keys";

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

const SHIFT = modSet(KeyMod.Shift);
const CTRL = modSet(KeyMod.Ctrl);
const ALT = modSet(KeyMod.Alt);
const SUPER = modSet(KeyMod.Super);
const CHORD = SHIFT | CTRL | ALT | SUPER;

export function chordOf(mods: BitSet<KeyMod>): BitSet<KeyMod> {
	return mods.intersection(CHORD);
}

export enum Screen {
	Any,
	Alternate,
	Primary,
}

struct Binding {
	code: string;
	mods: BitSet<KeyMod>;
	action: Action;
	screen: Screen;
}

when (macos) {
	export const CLIPBOARD_MODS: BitSet<KeyMod> = SUPER;
	export const APP_MODS: BitSet<KeyMod> = SUPER;
	const OS_CHORDS: Readonly<Vec<Binding>> = [];
} else when (windows) {
	export const CLIPBOARD_MODS: BitSet<KeyMod> = CTRL | SHIFT;
	export const APP_MODS: BitSet<KeyMod> = CTRL;
	const OS_CHORDS: Readonly<Vec<Binding>> = [
		{ code: "Insert", mods: CTRL, action: Action.Copy, screen: Screen.Any },
		{ code: "Insert", mods: SHIFT, action: Action.Paste, screen: Screen.Any },
		{ code: "Enter", mods: NO_MODS, action: Action.Copy, screen: Screen.Any },
	];
} else {
	export const CLIPBOARD_MODS: BitSet<KeyMod> = CTRL | SHIFT;
	export const APP_MODS: BitSet<KeyMod> = CTRL;
	const OS_CHORDS: Readonly<Vec<Binding>> = [
		{ code: "Insert", mods: CTRL, action: Action.Copy, screen: Screen.Any },
		{ code: "Insert", mods: SHIFT, action: Action.Paste, screen: Screen.Any },
	];
}

when (macos) {
	const TAB_DIGIT_MODS: BitSet<KeyMod> = SUPER;
	const WORKSPACE: Readonly<Vec<Binding>> = [
		{ code: "KeyD", mods: SUPER, action: Action.SplitRight, screen: Screen.Any },
		{ code: "KeyD", mods: SUPER | SHIFT, action: Action.SplitDown, screen: Screen.Any },
		{ code: "KeyH", mods: SUPER | SHIFT, action: Action.SplitLeft, screen: Screen.Any },
		{ code: "KeyJ", mods: SUPER | SHIFT, action: Action.SplitDown, screen: Screen.Any },
		{ code: "KeyK", mods: SUPER | SHIFT, action: Action.SplitUp, screen: Screen.Any },
		{ code: "KeyL", mods: SUPER | SHIFT, action: Action.SplitRight, screen: Screen.Any },
		{ code: "KeyH", mods: CTRL, action: Action.FocusPaneLeft, screen: Screen.Any },
		{ code: "KeyJ", mods: CTRL, action: Action.FocusPaneDown, screen: Screen.Any },
		{ code: "KeyK", mods: CTRL, action: Action.FocusPaneUp, screen: Screen.Any },
		{ code: "KeyL", mods: CTRL, action: Action.FocusPaneRight, screen: Screen.Any },
		{ code: "KeyW", mods: SUPER, action: Action.ClosePane, screen: Screen.Any },
		{ code: "BracketLeft", mods: SUPER, action: Action.FocusPanePrevious, screen: Screen.Any },
		{ code: "BracketRight", mods: SUPER, action: Action.FocusPaneNext, screen: Screen.Any },
		{ code: "ArrowLeft", mods: SUPER | ALT, action: Action.FocusPaneLeft, screen: Screen.Any },
		{ code: "ArrowRight", mods: SUPER | ALT, action: Action.FocusPaneRight, screen: Screen.Any },
		{ code: "ArrowUp", mods: SUPER | ALT, action: Action.FocusPaneUp, screen: Screen.Any },
		{ code: "ArrowDown", mods: SUPER | ALT, action: Action.FocusPaneDown, screen: Screen.Any },
		{ code: "ArrowLeft", mods: SUPER | CTRL, action: Action.ResizePaneLeft, screen: Screen.Any },
		{ code: "ArrowRight", mods: SUPER | CTRL, action: Action.ResizePaneRight, screen: Screen.Any },
		{ code: "ArrowUp", mods: SUPER | CTRL, action: Action.ResizePaneUp, screen: Screen.Any },
		{ code: "ArrowDown", mods: SUPER | CTRL, action: Action.ResizePaneDown, screen: Screen.Any },
		{ code: "Enter", mods: SUPER, action: Action.TogglePaneZoom, screen: Screen.Any },
		{ code: "KeyT", mods: SUPER, action: Action.NewTab, screen: Screen.Any },
		{ code: "KeyT", mods: SUPER | ALT, action: Action.NewTabOnHost, screen: Screen.Any },
		{ code: "KeyW", mods: SUPER | ALT, action: Action.CloseTab, screen: Screen.Any },
		{ code: "BracketLeft", mods: SUPER | SHIFT, action: Action.PreviousTab, screen: Screen.Any },
		{ code: "BracketRight", mods: SUPER | SHIFT, action: Action.NextTab, screen: Screen.Any },
		{ code: "KeyB", mods: SUPER, action: Action.ToggleSidebar, screen: Screen.Any },
		{ code: "KeyP", mods: SUPER, action: Action.FindAgent, screen: Screen.Any },
	];
} else {
	const TAB_DIGIT_MODS: BitSet<KeyMod> = ALT;
	const RESIZE_MODS: BitSet<KeyMod> = CTRL | SUPER | SHIFT;
	const WORKSPACE: Readonly<Vec<Binding>> = [
		{ code: "KeyO", mods: CTRL | SHIFT, action: Action.SplitRight, screen: Screen.Any },
		{ code: "KeyE", mods: CTRL | SHIFT, action: Action.SplitDown, screen: Screen.Any },
		{ code: "KeyW", mods: CTRL | SHIFT, action: Action.ClosePane, screen: Screen.Any },
		{ code: "BracketLeft", mods: CTRL | SUPER, action: Action.FocusPanePrevious, screen: Screen.Any },
		{ code: "BracketRight", mods: CTRL | SUPER, action: Action.FocusPaneNext, screen: Screen.Any },
		{ code: "ArrowLeft", mods: CTRL | ALT, action: Action.FocusPaneLeft, screen: Screen.Any },
		{ code: "ArrowRight", mods: CTRL | ALT, action: Action.FocusPaneRight, screen: Screen.Any },
		{ code: "ArrowLeft", mods: RESIZE_MODS, action: Action.ResizePaneLeft, screen: Screen.Any },
		{ code: "ArrowRight", mods: RESIZE_MODS, action: Action.ResizePaneRight, screen: Screen.Any },
		{ code: "ArrowUp", mods: RESIZE_MODS, action: Action.ResizePaneUp, screen: Screen.Any },
		{ code: "ArrowDown", mods: RESIZE_MODS, action: Action.ResizePaneDown, screen: Screen.Any },
		{ code: "Enter", mods: CTRL | SHIFT, action: Action.TogglePaneZoom, screen: Screen.Any },
		{ code: "KeyT", mods: CTRL | SHIFT, action: Action.NewTab, screen: Screen.Any },
		{ code: "KeyT", mods: CTRL | SHIFT | ALT, action: Action.NewTabOnHost, screen: Screen.Any },
		{ code: "PageUp", mods: CTRL, action: Action.PreviousTab, screen: Screen.Any },
		{ code: "PageDown", mods: CTRL, action: Action.NextTab, screen: Screen.Any },
		{ code: "KeyB", mods: CTRL | SHIFT, action: Action.ToggleSidebar, screen: Screen.Any },
		{ code: "KeyP", mods: CTRL | SHIFT, action: Action.FindAgent, screen: Screen.Any },
	];
}

const BINDINGS: Readonly<Vec<Binding>> = [
	{ code: "Enter", mods: CTRL, action: Action.TogglePaneZoom, screen: Screen.Any },
	{ code: "KeyC", mods: CLIPBOARD_MODS, action: Action.Copy, screen: Screen.Any },
	{ code: "KeyV", mods: CLIPBOARD_MODS, action: Action.Paste, screen: Screen.Any },
	{ code: "KeyA", mods: CLIPBOARD_MODS, action: Action.SelectAll, screen: Screen.Any },
	{ code: "KeyK", mods: CLIPBOARD_MODS, action: Action.ClearScrollback, screen: Screen.Any },
	{ code: "Equal", mods: APP_MODS, action: Action.IncreaseFontSize, screen: Screen.Any },
	{ code: "Equal", mods: APP_MODS | SHIFT, action: Action.IncreaseFontSize, screen: Screen.Any },
	{ code: "Minus", mods: APP_MODS, action: Action.DecreaseFontSize, screen: Screen.Any },
	{ code: "Digit0", mods: APP_MODS, action: Action.ResetFontSize, screen: Screen.Any },
	{ code: "Comma", mods: APP_MODS, action: Action.OpenConfig, screen: Screen.Any },
	{ code: "Comma", mods: APP_MODS | SHIFT, action: Action.ReloadConfig, screen: Screen.Any },
	{ code: "ArrowUp", mods: CTRL | SHIFT, action: Action.LineUp, screen: Screen.Any },
	{ code: "ArrowDown", mods: CTRL | SHIFT, action: Action.LineDown, screen: Screen.Any },
	{ code: "PageUp", mods: CTRL | SHIFT, action: Action.PageUp, screen: Screen.Any },
	{ code: "PageDown", mods: CTRL | SHIFT, action: Action.PageDown, screen: Screen.Any },
	{ code: "Home", mods: CTRL | SHIFT, action: Action.Top, screen: Screen.Any },
	{ code: "End", mods: CTRL | SHIFT, action: Action.Bottom, screen: Screen.Any },
	{ code: "ArrowUp", mods: CTRL | ALT, action: Action.PromptUp, screen: Screen.Any },
	{ code: "ArrowDown", mods: CTRL | ALT, action: Action.PromptDown, screen: Screen.Any },
	{ code: "PageUp", mods: SHIFT, action: Action.PageUp, screen: Screen.Primary },
	{ code: "PageDown", mods: SHIFT, action: Action.PageDown, screen: Screen.Primary },
	{ code: "Digit1", mods: TAB_DIGIT_MODS, action: Action.GotoTab1, screen: Screen.Any },
	{ code: "Digit2", mods: TAB_DIGIT_MODS, action: Action.GotoTab2, screen: Screen.Any },
	{ code: "Digit3", mods: TAB_DIGIT_MODS, action: Action.GotoTab3, screen: Screen.Any },
	{ code: "Digit4", mods: TAB_DIGIT_MODS, action: Action.GotoTab4, screen: Screen.Any },
	{ code: "Digit5", mods: TAB_DIGIT_MODS, action: Action.GotoTab5, screen: Screen.Any },
	{ code: "Digit6", mods: TAB_DIGIT_MODS, action: Action.GotoTab6, screen: Screen.Any },
	{ code: "Digit7", mods: TAB_DIGIT_MODS, action: Action.GotoTab7, screen: Screen.Any },
	{ code: "Digit8", mods: TAB_DIGIT_MODS, action: Action.GotoTab8, screen: Screen.Any },
	{ code: "Digit9", mods: TAB_DIGIT_MODS, action: Action.GotoTab9, screen: Screen.Any },
];

export struct Keybind {
	code: string;
	mods: BitSet<KeyMod>;
	text: string;
	action: Action;
	screen: Screen;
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

function modOf(name: string): KeyMod | null {
	return match (name) {
		"shift" => KeyMod.Shift,
		"ctrl" | "control" => KeyMod.Ctrl,
		"alt" | "opt" | "option" => KeyMod.Alt,
		"super" | "cmd" | "command" => KeyMod.Super,
		_ => null,
	};
}

const KEY_NAMES: Vec<string> = [
	"backquote", "backslash", "bracket_left", "bracket_right", "comma", "equal", "minus",
	"period", "quote", "semicolon", "slash", "backspace", "enter", "space", "tab", "escape",
	"delete", "end", "home", "insert", "page_down", "page_up", "arrow_down", "arrow_left",
	"arrow_right", "arrow_up", "numpad_add", "numpad_decimal", "numpad_divide", "numpad_enter",
	"numpad_multiply", "numpad_subtract",
];

function pascalCase(snake: string): string {
	let out = "";
	for (const part of snake.split("_")) {
		if (part.length > 0) { out += part[0].toUpperCase() + part.slice(1); }
	}
	return out;
}

function codeOf(name: string): string | null {
	if (name.length == 1 && name >= "a" && name <= "z") { return `Key${name.toUpperCase()}`; }
	if (name.length == 1 && name >= "0" && name <= "9") { return `Digit${name}`; }
	if (name.startsWith("key_") && name.length == 5 && name[4] >= "a" && name[4] <= "z") {
		return codeOf(name.slice(4));
	}
	if (name.startsWith("digit_") && name.length == 7 && name[6] >= "0" && name[6] <= "9") {
		return codeOf(name.slice(6));
	}
	if (name.startsWith("numpad_") && name.length == 8 && name[7] >= "0" && name[7] <= "9") {
		return pascalCase(name);
	}
	if (name.length >= 2 && name.length <= 3 && name[0] == "f") {
		const n = name.slice(1).parseInt();
		if (n >= 1 && n <= 24 && `f${n}` == name) { return `F${n}`; }
	}
	return KEY_NAMES.includes(name) ? pascalCase(name) : null;
}

export function keybind(
	keys: string,
	text: string,
	action: Action,
	screen: Screen,
): Result<Keybind, string> {
	let mods = NO_MODS;
	let code: string | null = null;
	for (const part of keys.split("+")) {
		const mod = modOf(part);
		if (mod !== null) {
			if (mods.has(mod)) { return Result.err(`"${keys}" names ${part} twice`); }
			mods = mods.incl(mod);
			continue;
		}
		if (code !== null) { return Result.err(`"${keys}" names more than one key`); }
		code = codeOf(part);
		if (code === null) {
			return Result.err(`"${keys}": "${part}" is not a key or modifier name`);
		}
	}
	if (code === null) { return Result.err(`"${keys}" names no key`); }
	return Result.ok({ code: code, mods: mods, text: text, action: action, screen: screen });
}

export struct KeyEntry {
	section: string;
	keys: string;
	action: string;
	text: string;
	screen: string;
}

function snakeCase(pascal: string): string {
	let out = "";
	for (let i = 0; i < pascal.length; i++) {
		const c = pascal[i];
		const upper = c >= "A" && c <= "Z";
		const digit = c >= "0" && c <= "9";
		const after = i > 0 ? pascal[i - 1] : "";
		const afterLetter = (after >= "a" && after <= "z") || (after >= "A" && after <= "Z");
		if (i > 0 && (upper || (digit && afterLetter))) { out += "_"; }
		out += c.toLowerCase();
	}
	return out;
}

function keyName(code: string): string {
	if (code.length == 4 && code.startsWith("Key")) { return code.slice(3).toLowerCase(); }
	if (code.length == 6 && code.startsWith("Digit")) { return code.slice(5); }
	if (code.length >= 2 && code.length <= 3 && code[0] == "F" && `F${code.slice(1).parseInt()}` == code) {
		return code.toLowerCase();
	}
	return snakeCase(code);
}

export function keysText(code: string, mods: BitSet<KeyMod>): string {
	const held = chordOf(mods);
	const parts: string[] = [];
	if (held.has(KeyMod.Ctrl)) { parts.push("ctrl"); }
	if (held.has(KeyMod.Alt)) { parts.push("alt"); }
	if (held.has(KeyMod.Shift)) { parts.push("shift"); }
	if (held.has(KeyMod.Super)) { parts.push("cmd"); }
	parts.push(keyName(code));
	return parts.join("+");
}

function actionName(action: Action): string {
	const named = NAMED.find((n: Named): boolean => n.action == action);
	return named !== undefined ? named.name : snakeCase(action.toString());
}

function entryOf(section: string, code: string, mods: BitSet<KeyMod>, action: Action, text: string, screen: Screen): KeyEntry {
	return {
		section: section, keys: keysText(code, mods), action: actionName(action), text: text,
		screen: screen.toString().toLowerCase(),
	};
}

export function keyList(user: Readonly<Span<Keybind>>): KeyEntry[] {
	const out: KeyEntry[] = [];
	for (const b of user) { out.push(entryOf("config", b.code, b.mods, b.action, b.text, b.screen)); }
	for (const b of BINDINGS) { out.push(entryOf("app", b.code, b.mods, b.action, "", b.screen)); }
	for (const b of OS_CHORDS) { out.push(entryOf("os", b.code, b.mods, b.action, "", b.screen)); }
	for (const b of WORKSPACE) { out.push(entryOf("workspace", b.code, b.mods, b.action, "", b.screen)); }
	return out;
}

function appliesOn(screen: Screen, altScreen: boolean): boolean {
	return screen == Screen.Any || screen == (altScreen ? Screen.Alternate : Screen.Primary);
}

export function bindFor(
	binds: Readonly<Span<Keybind>>,
	code: string,
	mods: BitSet<KeyMod>,
	altScreen: boolean,
): Keybind | null {
	const held = chordOf(mods);
	for (const b of binds) {
		if (b.code == code && b.mods == held && appliesOn(b.screen, altScreen)) { return { ...b }; }
	}
	return null;
}

function lookup(
	table: Readonly<Span<Binding>>,
	code: string,
	held: BitSet<KeyMod>,
	altScreen: boolean,
): Action | null {
	for (const b of table) {
		if (b.code == code && b.mods == held && appliesOn(b.screen, altScreen)) { return b.action; }
	}
	return null;
}

export function resolve(code: string, mods: BitSet<KeyMod>, altScreen: boolean): Action | null {
	const held = chordOf(mods);
	return lookup(BINDINGS, code, held, altScreen) ??
		lookup(OS_CHORDS, code, held, altScreen) ??
		lookup(WORKSPACE, code, held, altScreen);
}

const CAPS_LOCK = modSet(KeyMod.CapsLock);
const NUM_LOCK = modSet(KeyMod.NumLock);
const SHIFT_RIGHT = modSet(KeyMod.ShiftRight);

test "control enter zooms the pane on both terminal screens" {
	assert resolve("Enter", CTRL, false) == Action.TogglePaneZoom;
	assert resolve("Enter", CTRL, true) == Action.TogglePaneZoom;
}

test "copy and paste take cmd on macos, and ctrl shift or the insert pair elsewhere" {
	assert resolve("KeyC", CLIPBOARD_MODS, false) == Action.Copy;
	assert resolve("KeyV", CLIPBOARD_MODS, false) == Action.Paste;
	when (macos) {
		assert resolve("KeyV", CTRL | SHIFT, false) === null;
		assert resolve("KeyC", CTRL | SHIFT, false) === null;
		assert resolve("Insert", SHIFT, false) === null;
		assert resolve("Insert", CTRL, false) === null;
	} else {
		assert resolve("KeyV", SUPER, false) === null;
		assert resolve("Insert", CTRL, false) == Action.Copy;
		assert resolve("Insert", SHIFT, false) == Action.Paste;
	}
}

test "select all takes cmd a on macos and ctrl shift a elsewhere" {
	assert resolve("KeyA", CLIPBOARD_MODS, false) == Action.SelectAll;
	assert resolve("KeyA", CLIPBOARD_MODS, true) == Action.SelectAll;
	assert resolve("KeyA", NO_MODS, false) === null;
	assert resolve("KeyA", CTRL, false) === null;
}

test "clear scrollback takes cmd k on macos and ctrl shift k elsewhere" {
	assert resolve("KeyK", CLIPBOARD_MODS, false) == Action.ClearScrollback;
	assert resolve("KeyK", NO_MODS, false) === null;
}

test "font size keys take cmd on macos and ctrl elsewhere, with or without shift for plus" {
	assert resolve("Equal", APP_MODS, false) == Action.IncreaseFontSize;
	assert resolve("Equal", APP_MODS | SHIFT, true) == Action.IncreaseFontSize;
	assert resolve("Minus", APP_MODS, false) == Action.DecreaseFontSize;
	assert resolve("Digit0", APP_MODS, false) == Action.ResetFontSize;
	assert resolve("Minus", NO_MODS, false) === null;
	assert resolve("Digit0", SHIFT, false) === null;
}

test "the config keys take cmd comma to open and cmd shift comma to reload, ctrl elsewhere" {
	assert resolve("Comma", APP_MODS, false) == Action.OpenConfig;
	assert resolve("Comma", APP_MODS | SHIFT, true) == Action.ReloadConfig;
	assert resolve("Comma", NO_MODS, false) === null;
}

test "ctrl shift with an arrow, a page key, home or end scrolls the scrollback" {
	assert resolve("ArrowUp", CTRL | SHIFT, false) == Action.LineUp;
	assert resolve("ArrowDown", CTRL | SHIFT, false) == Action.LineDown;
	assert resolve("PageUp", CTRL | SHIFT, false) == Action.PageUp;
	assert resolve("PageDown", CTRL | SHIFT, false) == Action.PageDown;
	assert resolve("Home", CTRL | SHIFT, false) == Action.Top;
	assert resolve("End", CTRL | SHIFT, false) == Action.Bottom;
}

test "a chord needs exactly its modifiers" {
	assert resolve("KeyC", CTRL, false) === null;
	assert resolve("KeyC", SHIFT, false) === null;
	assert resolve("KeyC", SHIFT | CTRL | ALT, false) === null;
	assert resolve("KeyV", CTRL, false) === null;
	assert resolve("Enter", SHIFT, false) === null;
	assert resolve("ArrowUp", NO_MODS, false) === null;
	assert resolve("ArrowUp", SHIFT, false) === null;
}

test "lock and side bits do not change the chord" {
	assert resolve("ArrowUp", CTRL | SHIFT | NUM_LOCK, false) == Action.LineUp;
	assert resolve("ArrowUp", CTRL | SHIFT | SHIFT_RIGHT, false) == Action.LineUp;
	assert resolve("KeyV", CLIPBOARD_MODS | NUM_LOCK, false) == Action.Paste;
	assert resolve("KeyC", CLIPBOARD_MODS | CAPS_LOCK, false) == Action.Copy;
}

test "enter copies a selection on windows only" {
	when (windows) {
		assert resolve("Enter", NO_MODS, false) == Action.Copy;
		assert resolve("Enter", CAPS_LOCK, false) == Action.Copy;
	} else {
		assert resolve("Enter", NO_MODS, false) === null;
	}
}

test "shift page keys scroll the primary screen and reach a full-screen app on the alternate" {
	assert resolve("PageUp", SHIFT, false) == Action.PageUp;
	assert resolve("PageDown", SHIFT, false) == Action.PageDown;
	assert resolve("PageUp", SHIFT, true) === null;
	assert resolve("PageUp", CTRL | SHIFT, true) == Action.PageUp;
}

test "ctrl alt up and down jump between prompts, ctrl shift up and down scroll by line" {
	assert resolve("ArrowUp", CTRL | ALT, false) == Action.PromptUp;
	assert resolve("ArrowDown", CTRL | ALT, false) == Action.PromptDown;
	assert resolve("ArrowUp", CTRL | SHIFT, false) == Action.LineUp;
	assert resolve("ArrowUp", ALT, false) === null;
	assert resolve("ArrowUp", CTRL, false) === null;
}

test "a key with no binding resolves to nothing" {
	assert resolve("KeyA", NO_MODS, false) === null;
	assert resolve("KeyC", NO_MODS, false) === null;
	assert resolve("", NO_MODS, false) === null;
}

function bound(keys: string): string {
	const b = keybind(keys, "x", Action.SendText, Screen.Any);
	if (!b.ok) { return b.error; }
	return `${b.value.code} ${modsMask(b.value.mods)}`;
}

test "a keybind names its modifiers and one key, joined by plus signs" {
	assert bound("shift+enter") == "Enter 1";
	assert bound("ctrl+shift+h") == "KeyH 3";
	assert bound("control+key_h") == "KeyH 2";
	assert bound("alt+digit_1") == "Digit1 4";
	assert bound("super+arrow_up") == "ArrowUp 8";
	assert bound("page_down") == "PageDown 0";
	assert bound("f12") == "F12 0";
	assert bound("numpad_7") == "Numpad7 0";
}

test "a keybind that is not a trigger is refused by name" {
	assert bound("shift+entre") == `"shift+entre": "entre" is not a key or modifier name`;
	assert bound("ctrl+ctrl+a") == `"ctrl+ctrl+a" names ctrl twice`;
	assert bound("a+b") == `"a+b" names more than one key`;
	assert bound("ctrl+shift") == `"ctrl+shift" names no key`;
	assert bound("key_5") == `"key_5": "key_5" is not a key or modifier name`;
	assert bound("digit_a") == `"digit_a": "digit_a" is not a key or modifier name`;
	assert !keybind("f25", "x", Action.SendText, Screen.Any).ok;
	assert !keybind("f01", "x", Action.SendText, Screen.Any).ok;
}

test "a keybind's text answers exactly its chord, side and lock bits aside" {
	const binds: Vec<Keybind> = [
		{ code: "Enter", mods: SHIFT, text: "a", action: Action.SendText, screen: Screen.Any },
		{
			code: "KeyH",
			mods: CTRL | SHIFT,
			text: "b",
			action: Action.SendText,
			screen: Screen.Any,
		},
	];
	assert bindFor(binds, "Enter", SHIFT, false)?.text == "a";
	assert bindFor(binds, "Enter", SHIFT | SHIFT_RIGHT | NUM_LOCK, true)?.text == "a";
	assert bindFor(binds, "Enter", NO_MODS, false) === null;
	assert bindFor(binds, "Enter", SHIFT | CTRL, false) === null;
	assert bindFor(binds, "KeyH", CTRL | SHIFT, false)?.text == "b";
}

test "a keybind for one screen answers only on that screen" {
	const binds: Vec<Keybind> = [
		{
			code: "KeyW",
			mods: SUPER,
			text: "\x1b[119;9u",
			action: Action.SendText,
			screen: Screen.Alternate,
		},
		{
			code: "KeyW",
			mods: SUPER,
			text: "",
			action: Action.CloseWindow,
			screen: Screen.Primary,
		},
	];
	const inApp = bindFor(binds, "KeyW", SUPER, true);
	assert inApp !== null;
	if (inApp !== null) {
		assert inApp.action == Action.SendText && inApp.text == "\x1b[119;9u";
	}
	const atShell = bindFor(binds, "KeyW", SUPER, false);
	assert atShell !== null;
	if (atShell !== null) { assert atShell.action == Action.CloseWindow; }
}

test "the split, pane and tab keys take cmd on macos and ctrl with shift, alt or super elsewhere" {
	when (macos) {
		assert resolve("KeyD", SUPER, false) == Action.SplitRight;
		assert resolve("KeyD", SUPER | SHIFT, false) == Action.SplitDown;
		assert resolve("KeyH", SUPER | SHIFT, false) == Action.SplitLeft;
		assert resolve("KeyJ", SUPER | SHIFT, false) == Action.SplitDown;
		assert resolve("KeyK", SUPER | SHIFT, false) == Action.SplitUp;
		assert resolve("KeyL", SUPER | SHIFT, false) == Action.SplitRight;
		assert resolve("KeyH", CTRL, false) == Action.FocusPaneLeft;
		assert resolve("KeyJ", CTRL, false) == Action.FocusPaneDown;
		assert resolve("KeyK", CTRL, false) == Action.FocusPaneUp;
		assert resolve("KeyL", CTRL, false) == Action.FocusPaneRight;
		assert resolve("KeyW", SUPER, false) == Action.ClosePane;
		assert resolve("KeyW", SUPER | ALT, false) == Action.CloseTab;
		assert resolve("BracketLeft", SUPER, false) == Action.FocusPanePrevious;
		assert resolve("BracketRight", SUPER, false) == Action.FocusPaneNext;
		assert resolve("ArrowLeft", SUPER | ALT, false) == Action.FocusPaneLeft;
		assert resolve("ArrowRight", SUPER | ALT, false) == Action.FocusPaneRight;
		assert resolve("ArrowUp", SUPER | ALT, false) == Action.FocusPaneUp;
		assert resolve("ArrowDown", SUPER | ALT, false) == Action.FocusPaneDown;
		assert resolve("ArrowLeft", SUPER | CTRL, false) == Action.ResizePaneLeft;
		assert resolve("ArrowRight", SUPER | CTRL, false) == Action.ResizePaneRight;
		assert resolve("ArrowUp", SUPER | CTRL, false) == Action.ResizePaneUp;
		assert resolve("ArrowDown", SUPER | CTRL, false) == Action.ResizePaneDown;
		assert resolve("Enter", SUPER, false) == Action.TogglePaneZoom;
		assert resolve("Enter", SUPER | SHIFT, false) === null;
		assert resolve("KeyT", SUPER, false) == Action.NewTab;
		assert resolve("KeyT", SUPER | ALT, false) == Action.NewTabOnHost;
		assert resolve("BracketLeft", SUPER | SHIFT, false) == Action.PreviousTab;
		assert resolve("BracketRight", SUPER | SHIFT, false) == Action.NextTab;
		assert resolve("KeyB", SUPER, false) == Action.ToggleSidebar;
		assert resolve("KeyP", SUPER, false) == Action.FindAgent;
		assert resolve("KeyO", CTRL | SHIFT, false) === null;
	} else {
		assert resolve("KeyO", CTRL | SHIFT, false) == Action.SplitRight;
		assert resolve("KeyE", CTRL | SHIFT, false) == Action.SplitDown;
		assert resolve("KeyW", CTRL | SHIFT, false) == Action.ClosePane;
		assert resolve("BracketLeft", CTRL | SUPER, false) == Action.FocusPanePrevious;
		assert resolve("BracketRight", CTRL | SUPER, false) == Action.FocusPaneNext;
		assert resolve("ArrowLeft", CTRL | ALT, false) == Action.FocusPaneLeft;
		assert resolve("ArrowRight", CTRL | ALT, false) == Action.FocusPaneRight;
		assert resolve("ArrowLeft", CTRL | SUPER | SHIFT, false) == Action.ResizePaneLeft;
		assert resolve("ArrowRight", CTRL | SUPER | SHIFT, false) == Action.ResizePaneRight;
		assert resolve("ArrowUp", CTRL | SUPER | SHIFT, false) == Action.ResizePaneUp;
		assert resolve("ArrowDown", CTRL | SUPER | SHIFT, false) == Action.ResizePaneDown;
		assert resolve("Enter", CTRL | SHIFT, false) == Action.TogglePaneZoom;
		assert resolve("KeyT", CTRL | SHIFT, false) == Action.NewTab;
		assert resolve("KeyT", CTRL | SHIFT | ALT, false) == Action.NewTabOnHost;
		assert resolve("PageUp", CTRL, false) == Action.PreviousTab;
		assert resolve("PageDown", CTRL, true) == Action.NextTab;
		assert resolve("KeyB", CTRL | SHIFT, false) == Action.ToggleSidebar;
		assert resolve("KeyP", CTRL | SHIFT, false) == Action.FindAgent;
		assert resolve("KeyB", CTRL, false) === null;
		assert resolve("KeyD", SUPER, false) === null;
	}
}

test "the tab digits go to tabs one to nine and leave zero to the font size" {
	assert resolve("Digit1", TAB_DIGIT_MODS, false) == Action.GotoTab1;
	assert resolve("Digit5", TAB_DIGIT_MODS, true) == Action.GotoTab5;
	assert resolve("Digit9", TAB_DIGIT_MODS, false) == Action.GotoTab9;
	when (macos) {
		assert resolve("Digit0", SUPER, false) == Action.ResetFontSize;
	} else {
		assert resolve("Digit1", ALT, false) == Action.GotoTab1;
		assert resolve("Digit0", ALT, false) === null;
	}
}

test "the pane keys leave the earlier scroll and prompt keys where they were" {
	assert resolve("ArrowUp", CTRL | ALT, false) == Action.PromptUp;
	assert resolve("ArrowDown", CTRL | ALT, false) == Action.PromptDown;
	assert resolve("PageUp", CTRL | SHIFT, false) == Action.PageUp;
	assert resolve("ArrowUp", CTRL | SHIFT, false) == Action.LineUp;
}

test "every workspace action has a name a keybind can give, and no default moves or renames a tab or adds a host" {
	const names = ["split_right", "split_down", "split_left", "split_up", "close_pane", "focus_pane_left", "focus_pane_right",
		"focus_pane_up", "focus_pane_down", "focus_pane_previous", "focus_pane_next",
		"resize_pane_left", "resize_pane_right", "resize_pane_up", "resize_pane_down",
		"toggle_pane_zoom", "new_tab", "close_tab", "previous_tab", "next_tab", "goto_tab_1",
		"goto_tab_9", "move_tab_left", "move_tab_right", "rename_tab", "toggle_sidebar",
		"new_tab_on_host", "add_remote_host", "remove_remote_host", "find_agent"];
	for (const name of names) { assert actionNamed(name) !== null; }
	assert actionNamed("goto_tab_9") == Action.GotoTab9;
	assert actionNamed("goto_tab_0") === null;
	for (const b of BINDINGS) {
		assert b.action != Action.MoveTabLeft && b.action != Action.RenameTab;
		assert b.action != Action.AddRemoteHost && b.action != Action.RemoveRemoteHost;
	}
	for (const b of WORKSPACE) {
		assert b.action != Action.MoveTabRight && b.action != Action.RenameTab;
		assert b.action != Action.AddRemoteHost && b.action != Action.RemoveRemoteHost;
	}
}

test "the Keybind.action union of the published api names the same actions as the bindings table" {
	const api = readFile(`${cwd()}/assets/haro/index.ms`);
	assert api.ok;
	const text = api.ok ? api.value : "";
	const from = text.indexOf("action?:");
	const to = text.indexOf(";", from);
	const union = text.slice(from, to).split("\n").map((l: string): string => l.trim())
		.filter((l: string): boolean => l.startsWith("| \""))
		.map((l: string): string => l.slice(3, l.length - 1));
	assert union.slice().sort().join(", ") == actionNames().split(", ").sort().join(", "), `${union.join(", ")} != ${actionNames()}`;
}

test "every listed key reads back as the same key in the config's own syntax" {
	const listed = keyList([]);
	assert listed.length > 30, `${listed.length} keys`;
	assert listed.some((k: KeyEntry): boolean => k.keys == "ctrl+enter" && k.action == "toggle_pane_zoom" && k.section == "app");
	for (const k of listed) {
		const back = keybind(k.keys, "", Action.SendText, Screen.Any);
		assert back.ok, `${k.keys}: ${back.ok ? "" : back.error}`;
		if (back.ok) { assert keysText(back.value.code, back.value.mods) == k.keys, `${k.keys} became ${keysText(back.value.code, back.value.mods)}`; }
	}
	const user = keybind("ctrl+shift+numpad_1", "hi", Action.SendText, Screen.Primary);
	assert user.ok;
	if (user.ok) {
		const first = keyList([user.value])[0];
		assert first.section == "config" && first.keys == "ctrl+shift+numpad_1" && first.text == "hi" && first.screen == "primary",
			`${first.section} ${first.keys} ${first.text} ${first.screen}`;
	}
}
