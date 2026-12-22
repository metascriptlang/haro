import { KeyMod, NO_MODS, modSet } from "../keys/keys";
import {
	Action,
	KeyEntry,
	Keybind,
	Screen,
	actionName,
	actionNamed,
	keybind,
} from "./bindings";
import { chordOf, keysText } from "./keySyntax";

const SHIFT = modSet(KeyMod.Shift);
const CTRL = modSet(KeyMod.Ctrl);
const ALT = modSet(KeyMod.Alt);
const SUPER = modSet(KeyMod.Super);

function on(
	code: string,
	mods: BitSet<KeyMod>,
	action: Action,
	screen: Screen = Screen.Any,
): Keybind {
	return { code: code, mods: mods, text: "", action: action, screen: screen };
}

when (macos) {
	export const CLIPBOARD_MODS: BitSet<KeyMod> = SUPER;
	export const APP_MODS: BitSet<KeyMod> = SUPER;
	const OS_CHORDS: Readonly<Vec<Keybind>> = [];
} else when (windows) {
	export const CLIPBOARD_MODS: BitSet<KeyMod> = CTRL | SHIFT;
	export const APP_MODS: BitSet<KeyMod> = CTRL;
	const OS_CHORDS: Readonly<Vec<Keybind>> = [
		on("Insert", CTRL, Action.Copy),
		on("Insert", SHIFT, Action.Paste),
		on("Enter", NO_MODS, Action.Copy),
	];
} else {
	export const CLIPBOARD_MODS: BitSet<KeyMod> = CTRL | SHIFT;
	export const APP_MODS: BitSet<KeyMod> = CTRL;
	const OS_CHORDS: Readonly<Vec<Keybind>> = [
		on("Insert", CTRL, Action.Copy),
		on("Insert", SHIFT, Action.Paste),
	];
}

when (macos) {
	const TAB_DIGIT_MODS: BitSet<KeyMod> = SUPER;
	const WORKSPACE: Readonly<Vec<Keybind>> = [
		on("KeyD", SUPER, Action.SplitRight),
		on("KeyD", SUPER | SHIFT, Action.SplitDown),
		on("KeyH", SUPER | SHIFT, Action.SplitLeft),
		on("KeyJ", SUPER | SHIFT, Action.SplitDown),
		on("KeyK", SUPER | SHIFT, Action.SplitUp),
		on("KeyL", SUPER | SHIFT, Action.SplitRight),
		on("KeyH", CTRL, Action.FocusPaneLeft),
		on("KeyJ", CTRL, Action.FocusPaneDown),
		on("KeyK", CTRL, Action.FocusPaneUp),
		on("KeyL", CTRL, Action.FocusPaneRight),
		on("KeyW", SUPER, Action.ClosePane),
		on("BracketLeft", SUPER, Action.FocusPanePrevious),
		on("BracketRight", SUPER, Action.FocusPaneNext),
		on("ArrowLeft", SUPER | ALT, Action.FocusPaneLeft),
		on("ArrowRight", SUPER | ALT, Action.FocusPaneRight),
		on("ArrowUp", SUPER | ALT, Action.FocusPaneUp),
		on("ArrowDown", SUPER | ALT, Action.FocusPaneDown),
		on("ArrowLeft", SUPER | CTRL, Action.ResizePaneLeft),
		on("ArrowRight", SUPER | CTRL, Action.ResizePaneRight),
		on("ArrowUp", SUPER | CTRL, Action.ResizePaneUp),
		on("ArrowDown", SUPER | CTRL, Action.ResizePaneDown),
		on("Enter", SUPER, Action.TogglePaneZoom),
		on("KeyT", SUPER, Action.NewTab),
		on("KeyT", SUPER | ALT, Action.NewTabOnHost),
		on("KeyW", SUPER | ALT, Action.CloseTab),
		on("BracketLeft", SUPER | SHIFT, Action.PreviousTab),
		on("BracketRight", SUPER | SHIFT, Action.NextTab),
		on("KeyB", SUPER, Action.ToggleSidebar),
		on("KeyP", SUPER, Action.FindAgent),
	];
} else {
	const TAB_DIGIT_MODS: BitSet<KeyMod> = ALT;
	const RESIZE_MODS: BitSet<KeyMod> = CTRL | SUPER | SHIFT;
	const WORKSPACE: Readonly<Vec<Keybind>> = [
		on("KeyO", CTRL | SHIFT, Action.SplitRight),
		on("KeyE", CTRL | SHIFT, Action.SplitDown),
		on("KeyW", CTRL | SHIFT, Action.ClosePane),
		on("BracketLeft", CTRL | SUPER, Action.FocusPanePrevious),
		on("BracketRight", CTRL | SUPER, Action.FocusPaneNext),
		on("ArrowLeft", CTRL | ALT, Action.FocusPaneLeft),
		on("ArrowRight", CTRL | ALT, Action.FocusPaneRight),
		on("ArrowLeft", RESIZE_MODS, Action.ResizePaneLeft),
		on("ArrowRight", RESIZE_MODS, Action.ResizePaneRight),
		on("ArrowUp", RESIZE_MODS, Action.ResizePaneUp),
		on("ArrowDown", RESIZE_MODS, Action.ResizePaneDown),
		on("Enter", CTRL | SHIFT, Action.TogglePaneZoom),
		on("KeyT", CTRL | SHIFT, Action.NewTab),
		on("KeyT", CTRL | SHIFT | ALT, Action.NewTabOnHost),
		on("PageUp", CTRL, Action.PreviousTab),
		on("PageDown", CTRL, Action.NextTab),
		on("KeyB", CTRL | SHIFT, Action.ToggleSidebar),
		on("KeyP", CTRL | SHIFT, Action.FindAgent),
	];
}

const BINDINGS: Readonly<Vec<Keybind>> = [
	on("Enter", CTRL, Action.TogglePaneZoom),
	on("KeyC", CLIPBOARD_MODS, Action.Copy),
	on("KeyV", CLIPBOARD_MODS, Action.Paste),
	on("KeyA", CLIPBOARD_MODS, Action.SelectAll),
	on("KeyK", CLIPBOARD_MODS, Action.ClearScrollback),
	on("Equal", APP_MODS, Action.IncreaseFontSize),
	on("Equal", APP_MODS | SHIFT, Action.IncreaseFontSize),
	on("Minus", APP_MODS, Action.DecreaseFontSize),
	on("Digit0", APP_MODS, Action.ResetFontSize),
	on("Comma", APP_MODS, Action.OpenConfig),
	on("Comma", APP_MODS | SHIFT, Action.ReloadConfig),
	on("ArrowUp", CTRL | SHIFT, Action.LineUp),
	on("ArrowDown", CTRL | SHIFT, Action.LineDown),
	on("PageUp", CTRL | SHIFT, Action.PageUp),
	on("PageDown", CTRL | SHIFT, Action.PageDown),
	on("Home", CTRL | SHIFT, Action.Top),
	on("End", CTRL | SHIFT, Action.Bottom),
	on("ArrowUp", CTRL | ALT, Action.PromptUp),
	on("ArrowDown", CTRL | ALT, Action.PromptDown),
	on("PageUp", SHIFT, Action.PageUp, Screen.Primary),
	on("PageDown", SHIFT, Action.PageDown, Screen.Primary),
	on("Digit1", TAB_DIGIT_MODS, Action.GotoTab1),
	on("Digit2", TAB_DIGIT_MODS, Action.GotoTab2),
	on("Digit3", TAB_DIGIT_MODS, Action.GotoTab3),
	on("Digit4", TAB_DIGIT_MODS, Action.GotoTab4),
	on("Digit5", TAB_DIGIT_MODS, Action.GotoTab5),
	on("Digit6", TAB_DIGIT_MODS, Action.GotoTab6),
	on("Digit7", TAB_DIGIT_MODS, Action.GotoTab7),
	on("Digit8", TAB_DIGIT_MODS, Action.GotoTab8),
	on("Digit9", TAB_DIGIT_MODS, Action.GotoTab9),
];

function entryOf(section: string, bind: Keybind): KeyEntry {
	return {
		section: section,
		keys: keysText(bind.code, bind.mods),
		action: actionName(bind.action),
		text: bind.text,
		screen: bind.screen.toString().toLowerCase(),
	};
}

export function keyList(user: Readonly<Span<Keybind>>): KeyEntry[] {
	const out: KeyEntry[] = [];
	for (const b of user) { out.push(entryOf("config", b)); }
	for (const b of BINDINGS) { out.push(entryOf("app", b)); }
	for (const b of OS_CHORDS) { out.push(entryOf("os", b)); }
	for (const b of WORKSPACE) { out.push(entryOf("workspace", b)); }
	return out;
}

function appliesOn(screen: Screen, altScreen: boolean): boolean {
	return (
		screen == Screen.Any ||
		screen == (altScreen ? Screen.Alternate : Screen.Primary)
	);
}

function answers(
	this bind: Keybind,
	code: string,
	held: BitSet<KeyMod>,
	altScreen: boolean,
): boolean {
	return bind.code == code && bind.mods == held &&
		appliesOn(bind.screen, altScreen);
}

export function bindFor(
	binds: Readonly<Span<Keybind>>,
	code: string,
	mods: BitSet<KeyMod>,
	altScreen: boolean,
): Keybind | null {
	const held = chordOf(mods);
	for (const b of binds) {
		if (b.answers(code, held, altScreen)) { return { ...b }; }
	}
	return null;
}

function lookup(
	table: Readonly<Span<Keybind>>,
	code: string,
	held: BitSet<KeyMod>,
	altScreen: boolean,
): Action | null {
	for (const b of table) {
		if (b.answers(code, held, altScreen)) { return b.action; }
	}
	return null;
}

export function resolve(
	code: string,
	mods: BitSet<KeyMod>,
	altScreen: boolean,
): Action | null {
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

test "a keybind's text answers exactly its chord, side and lock bits aside" {
	const binds: Vec<Keybind> = [
		{
			code: "Enter",
			mods: SHIFT,
			text: "a",
			action: Action.SendText,
			screen: Screen.Any,
		},
		{
			code: "KeyH",
			mods: CTRL | SHIFT,
			text: "b",
			action: Action.SendText,
			screen: Screen.Any,
		},
	];
	assert bindFor(binds, "Enter", SHIFT, false)?.text == "a";
	assert bindFor(binds, "Enter", SHIFT | SHIFT_RIGHT | NUM_LOCK, true)?.text ==
		"a";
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
		assert resolve("BracketLeft", CTRL | SUPER, false) ==
			Action.FocusPanePrevious;
		assert resolve("BracketRight", CTRL | SUPER, false) == Action.FocusPaneNext;
		assert resolve("ArrowLeft", CTRL | ALT, false) == Action.FocusPaneLeft;
		assert resolve("ArrowRight", CTRL | ALT, false) == Action.FocusPaneRight;
		const resize = CTRL | SUPER | SHIFT;
		assert resolve("ArrowLeft", resize, false) == Action.ResizePaneLeft;
		assert resolve("ArrowRight", resize, false) == Action.ResizePaneRight;
		assert resolve("ArrowUp", resize, false) == Action.ResizePaneUp;
		assert resolve("ArrowDown", resize, false) == Action.ResizePaneDown;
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
	const names = [
		"split_right", "split_down", "split_left", "split_up", "close_pane",
		"focus_pane_left", "focus_pane_right", "focus_pane_up", "focus_pane_down",
		"focus_pane_previous", "focus_pane_next", "resize_pane_left",
		"resize_pane_right", "resize_pane_up", "resize_pane_down",
		"toggle_pane_zoom", "new_tab", "close_tab", "previous_tab", "next_tab",
		"goto_tab_1", "goto_tab_9", "move_tab_left", "move_tab_right", "rename_tab",
		"toggle_sidebar", "new_tab_on_host", "add_remote_host",
		"remove_remote_host", "find_agent",
	];
	for (const name of names) { assert actionNamed(name) !== null; }
	assert actionNamed("goto_tab_9") == Action.GotoTab9;
	assert actionNamed("goto_tab_0") === null;
	for (const b of BINDINGS) {
		assert b.action != Action.MoveTabLeft && b.action != Action.RenameTab;
		assert b.action != Action.AddRemoteHost &&
			b.action != Action.RemoveRemoteHost;
	}
	for (const b of WORKSPACE) {
		assert b.action != Action.MoveTabRight && b.action != Action.RenameTab;
		assert b.action != Action.AddRemoteHost &&
			b.action != Action.RemoveRemoteHost;
	}
}

test "every listed key reads back as the same key in the config's own syntax" {
	const listed = keyList([]);
	assert listed.length > 30, `${listed.length} keys`;
	assert listed.some(
		(k: KeyEntry): boolean =>
			k.keys == "ctrl+enter" &&
			k.action == "toggle_pane_zoom" &&
			k.section == "app",
	);
	for (const k of listed) {
		const back = keybind(k.keys, "", Action.SendText, Screen.Any);
		assert back.ok, `${k.keys}: ${back.ok ? "" : back.error}`;
		if (back.ok) {
			const again = keysText(back.value.code, back.value.mods);
			assert again == k.keys, `${k.keys} became ${again}`;
		}
	}
	const user = keybind(
		"ctrl+shift+numpad_1",
		"hi",
		Action.SendText,
		Screen.Primary,
	);
	assert user.ok;
	if (user.ok) {
		const first = keyList([user.value])[0];
		const read = [first.section, first.keys, first.text, first.screen];
		assert read.join(" ") == "config ctrl+shift+numpad_1 hi primary",
			read.join(" ");
	}
}
