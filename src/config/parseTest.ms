import { JSON } from "std/core/json";
import { Predicting } from "../controller/predict";
import { Action, Screen, actionNames } from "../input/bindings";
import { KeyMod, OptionAsAlt, modSet } from "../keys/keys";
import { PARTICLE_DENSITY } from "../term/dust";
import { Rgb, SCROLLBACK_LINES } from "../vt/vt";
import {
	DividerStyle,
	PaneCwd,
	PaneTitle,
	SidebarSide,
	defaults,
	dividerCellsOf,
	fontPx,
	startDirectory,
} from "./config";
import { parse } from "./parse";

function refusal(json: string): string {
	const c = parse(json);
	if (c.ok) {
		return "";
	}
	return c.error;
}

test "an empty config keeps every default" {
	const c = parse("{}");
	assert c.ok;
	assert c.value.fontFamily.length == 0;
	assert c.value.fontSize == defaults().fontSize;
	when (macos) { assert c.value.fontPx() == 13; }
	else { assert c.value.fontPx() == 14; }
	assert c.value.padding == 0;
	assert c.value.command == defaults().command;
	assert c.value.shellIntegration;
	assert !c.value.copyOnSelect;
	assert c.value.cursor.glitch &&
		c.value.cursor.trail &&
		c.value.cursor.dust == PARTICLE_DENSITY;
	assert c.value.scrollback == SCROLLBACK_LINES;
	assert c.value.palette.length == 0;
	assert c.value.keybinds.length == 0;
	assert c.value.optionAsAlt == OptionAsAlt.Neither;
	assert c.value.dividerStyle == DividerStyle.Cell;
	assert c.value.dividerColor === null && c.value.focusedDividerColor === null;
	assert c.value.paneGap == 0;
	assert c.value.paneTitle == PaneTitle.Border;
	const headed = dividerCellsOf(c.value);
	assert headed.cols == 1 && headed.rows == 2;
	const bare = dividerCellsOf({ ...c.value, paneTitle: PaneTitle.None });
	assert bare.cols == 1 && bare.rows == 1;
	assert c.value.paneResizeStep == 10;
	assert c.value.sidebarPosition == SidebarSide.Left;
	assert c.value.sidebarVisible;
	assert c.value.sidebarWidth === null;
	assert c.value.confirmClose;
	assert c.value.agentResume;
	assert c.value.newPaneCwd == PaneCwd.Focused;
}

test "the pane, sidebar and close fields a config gives replace the defaults" {
	const c = parse(
		`{"dividerStyle":"line","dividerColor":"#414868","focusedDividerColor":"#7aa2f7",` +
			`"paneGap":4,"paneTitle":"none","paneResizeStep":5,"sidebarPosition":"right",` +
			`"sidebarVisible":false,"sidebarWidth":30,"confirmClose":false,"agentResume":false,"newPaneCwd":"start"}`,
	);
	assert c.ok;
	const divider: Rgb = { r: 65, g: 72, b: 104 };
	const focused: Rgb = { r: 122, g: 162, b: 247 };
	assert c.value.dividerStyle == DividerStyle.Line;
	const thin = dividerCellsOf(c.value);
	assert thin.cols == 0 && thin.rows == 0;
	assert c.value.dividerColor == divider;
	assert c.value.focusedDividerColor == focused;
	assert c.value.paneGap == 4;
	assert c.value.paneTitle == PaneTitle.None;
	assert c.value.paneResizeStep == 5;
	assert c.value.sidebarPosition == SidebarSide.Right;
	assert !c.value.sidebarVisible;
	assert c.value.sidebarWidth == 30;
	assert !c.value.confirmClose;
	assert !c.value.agentResume;
	assert c.value.newPaneCwd == PaneCwd.Start;
}

test "an agent's turn that comes back sounds unless the config turns it off, with a file of its own when it names one" {
	const unset = parse("{}");
	assert unset.ok && unset.value.agentSound;
	assert unset.value.agentSoundFile === null;
	const off = parse(`{"agentSound":false}`);
	assert off.ok && !off.value.agentSound;
	const own = parse(`{"agentSoundFile":"~/sounds/bell.wav"}`);
	assert own.ok && own.value.agentSoundFile == "~/sounds/bell.wav";
	assert refusal(`{"agentSoundFile":"bell.wav"}`) ==
		`agentSoundFile "bell.wav" must be an absolute path or a path under ~/`;
	assert refusal(`{"agentSoundFile":"~/bell.aiff"}`)
		.startsWith("agentSoundFile: unsupported audio format .aiff");
}

test "remote prediction is auto unless the config turns it on or off" {
	const unset = parse("{}");
	assert unset.ok && unset.value.remotePrediction == Predicting.Auto;
	const on = parse(`{"remotePrediction":"on"}`);
	assert on.ok && on.value.remotePrediction == Predicting.On;
	const off = parse(`{"remotePrediction":"off"}`);
	assert off.ok && off.value.remotePrediction == Predicting.Off;
	assert refusal(`{"remotePrediction":"always"}`) ==
		`remotePrediction: "always" must be auto, on or off`;
}

test "the server listens on the tailnet only when the config turns it on, at its port" {
	const off = parse("{}");
	assert off.ok &&
		!off.value.serverTailnet &&
		off.value.serverTailnetPort == defaults().serverTailnetPort;
	const on = parse(`{"serverTailnet":true,"serverTailnetPort":9001}`);
	assert on.ok && on.value.serverTailnet && on.value.serverTailnetPort == 9001;
	assert refusal(`{"serverTailnetPort":0}`) ==
		"serverTailnetPort must be a port from 1 to 65535";
	assert refusal(`{"serverTailnetPort":65536}`) ==
		"serverTailnetPort must be a port from 1 to 65535";
	assert refusal(`{"serverTailnet":"yes"}`) != "";
}

test "a remote host is a label and the ssh destination that reaches it" {
	const none = parse("{}");
	assert none.ok && none.value.remoteHosts.length == 0;
	const two = parse(
		`{"remoteHosts":[{"label":"build","address":"build.example.ts.net"},` +
			`{"label":"gpu","address":"me@gpu"}]}`,
	);
	assert two.ok;
	if (two.ok) {
		const hosts = two.value.remoteHosts;
		assert hosts.length == 2;
		assert hosts[0].label == "build" &&
			hosts[0].address == "build.example.ts.net";
		assert hosts[1].label == "gpu" && hosts[1].address == "me@gpu";
	}
}

test "a remote host without a label or with a bad address or a taken label is refused by name" {
	assert refusal(`{"remoteHosts":{}}`) == "remoteHosts must be an array";
	assert refusal(`{"remoteHosts":["box"]}`) ==
		"remoteHosts[0] must be { label, address }";
	assert refusal(`{"remoteHosts":[{"address":"box"}]}`) ==
		"remoteHosts[0] must give a label and an address";
	assert refusal(`{"remoteHosts":[{"label":"","address":"box"}]}`) ==
		"remoteHosts[0] must give a label and an address";
	assert refusal(`{"remoteHosts":[{"label":"b","address":"-x"}]}`) ==
		`remoteHosts[0].address: "-x" starts with -, which ssh reads as an option`;
	assert refusal(`{"remoteHosts":[{"label":"b","address":"box","port":1}]}`) ==
		`remoteHosts[0]: unknown field "port", expected label and address`;
	assert refusal(
		`{"remoteHosts":[{"label":"b","address":"x"},{"label":"b","address":"y"}]}`,
	) == `remoteHosts[1]: the label "b" is taken by remoteHosts[0]`;
}

test "a pane, sidebar or close field the config cannot use is refused by name" {
	assert refusal(`{"dividerStyle":"dashed"}`) ==
		`dividerStyle: "dashed" must be cell or line`;
	assert refusal(`{"dividerColor":"blue"}`) ==
		`dividerColor: "blue" is not a #rrggbb colour`;
	assert refusal(`{"focusedDividerColor":1}`) ==
		"focusedDividerColor must be a string";
	assert refusal(`{"paneGap":-1}`) == "paneGap -1 must be from 0 to 64 pixels";
	assert refusal(`{"paneGap":65}`) == "paneGap 65 must be from 0 to 64 pixels";
	assert refusal(`{"paneGap":64}`) == "";
	assert refusal(`{"paneTitle":"top"}`) ==
		`paneTitle: "top" must be border or none`;
	assert refusal(`{"paneResizeStep":0}`) ==
		"paneResizeStep must be a whole number of cells from 1 to 1000";
	assert refusal(`{"paneResizeStep":2.5}`) ==
		"paneResizeStep must be a whole number of cells from 1 to 1000";
	assert refusal(`{"sidebarPosition":"top"}`) ==
		`sidebarPosition: "top" must be left or right`;
	assert refusal(`{"sidebarVisible":"yes"}`) ==
		"sidebarVisible must be true or false";
	assert refusal(`{"sidebarWidth":7}`) ==
		"sidebarWidth must be a whole number of cells from 8 to 200";
	assert refusal(`{"sidebarWidth":201}`) ==
		"sidebarWidth must be a whole number of cells from 8 to 200";
	assert refusal(`{"confirmClose":0}`) == "confirmClose must be true or false";
	assert refusal(`{"newPaneCwd":"home"}`) ==
		`newPaneCwd: "home" must be focused or start`;
}

test "the fields a config gives replace the defaults" {
	const c = parse(
		`{"fontFamily":"Operator Saigon","fontSize":10.8,"padding":6,"command":"cmd.exe",` +
			`"shellIntegration":false,"copyOnSelect":true,` +
			`"cursor":{"glitch":false,"trail":false,"dust":0},` +
			`"scrollback":50000,"background":"#1a1b26","foreground":"#A9B1D6",` +
			`"palette":["#32344a","#f7768e"],` +
			`"keybinds":[{"keys":"shift+enter","text":"\\u001b[13;2u"}]}`,
	);
	assert c.ok;
	assert c.value.fontFamily.length == 1;
	assert c.value.fontFamily[0] == "Operator Saigon";
	assert c.value.fontSize == 10.8;
	assert c.value.padding == 6;
	assert c.value.command == "cmd.exe";
	assert !c.value.shellIntegration;
	assert c.value.copyOnSelect;
	assert !c.value.cursor.glitch &&
		!c.value.cursor.trail &&
		c.value.cursor.dust == 0;
	assert c.value.scrollback == 50000;
	const background: Rgb = { r: 26, g: 27, b: 38 };
	const foreground: Rgb = { r: 169, g: 177, b: 214 };
	const red: Rgb = { r: 247, g: 118, b: 142 };
	assert c.value.background == background;
	assert c.value.foreground == foreground;
	assert c.value.palette.length == 2;
	assert c.value.palette[1] == red;
	assert c.value.keybinds[0].code == "Enter";
	assert c.value.keybinds[0].mods == modSet(KeyMod.Shift);
	assert c.value.keybinds[0].text == "\x1b[13;2u";
	assert c.value.keybinds[0].screen == Screen.Any;
}

test "a keybind runs an action or keeps to one screen when its config says so" {
	const c = parse(
		`{"keybinds":[{"keys":"super+w","text":"\\u001b[119;9u","mode":"alt"},` +
			`{"keys":"super+w","action":"close_window","mode":"~alt"}]}`,
	);
	assert c.ok;
	assert c.value.keybinds.length == 2;
	assert c.value.keybinds[0].action == Action.SendText;
	assert c.value.keybinds[0].text == "\x1b[119;9u";
	assert c.value.keybinds[0].screen == Screen.Alternate;
	assert c.value.keybinds[1].action == Action.CloseWindow;
	assert c.value.keybinds[1].screen == Screen.Primary;
}

test "a keybind delivers a command to a views.ms view" {
	const c = parse(
		`{"keybinds":[{"keys":"cmd+shift+s","view":"statusBar.toggle"}]}`,
	);
	assert c.ok, c.ok ? "" : c.error;
	assert c.value.keybinds[0].action == Action.ViewCommand;
	assert c.value.keybinds[0].text == "statusBar.toggle";
}

test "a keybind can name every built-in action by its snake_case name" {
	const names = [
		"copy",
		"paste",
		"scroll_line_up",
		"scroll_line_down",
		"scroll_page_up",
		"scroll_page_down",
		"scroll_to_top",
		"scroll_to_bottom",
		"prompt_up",
		"prompt_down",
		"close_window",
		"split_right",
		"close_pane",
		"goto_tab_3",
		"toggle_sidebar",
	];
	for (const name of names) {
		assert refusal(`{"keybinds":[{"keys":"super+j","action":"${name}"}]}`) ==
			"";
	}
	const c = parse(
		`{"keybinds":[{"keys":"super+j","action":"scroll_to_top","mode":"~alt"}]}`,
	);
	assert c.ok;
	assert c.value.keybinds[0].action == Action.Top;
	assert c.value.keybinds[0].screen == Screen.Primary;
}

test "a field msc prints as null is a field the config left out" {
	const c = parse(
		`{"fontSize":null,"keybinds":[` +
			`{"keys":"super+w","text":"x","action":null,"mode":null}]}`,
	);
	assert c.ok;
	assert c.value.fontSize == defaults().fontSize;
	assert c.value.keybinds[0].action == Action.SendText;
	assert c.value.keybinds[0].screen == Screen.Any;
}

test "Option acts as Alt on the sides the config names" {
	const sides = (name: string): OptionAsAlt | null => {
		const c = parse(`{"optionAsAlt":"${name}"}`);
		return c.ok ? c.value.optionAsAlt : null;
	};
	assert sides("neither") == OptionAsAlt.Neither;
	assert sides("left") == OptionAsAlt.Left;
	assert sides("right") == OptionAsAlt.Right;
	assert sides("both") == OptionAsAlt.Both;
}

test "a list of font families keeps its order, the first one primary and the rest its fallbacks" {
	const c = parse(
		`{"fontFamily":["Operator Saigon","OperatorMono Nerd Font Mono"]}`,
	);
	assert c.ok;
	assert c.value.fontFamily.length == 2;
	assert c.value.fontFamily[0] == "Operator Saigon";
	assert c.value.fontFamily[1] == "OperatorMono Nerd Font Mono";
}

test "a field the config cannot use is refused by name" {
	assert refusal(`{"fontFamily":12}`) ==
		"fontFamily must be a family name or a list of them";
	assert refusal(`{"fontFamily":["Operator Saigon",12]}`) ==
		"fontFamily[1] must be a string";
	assert refusal(`{"fontsize":10}`) == `unknown config field "fontsize"`;
	assert refusal(`{"fontsize":null}`) == `unknown config field "fontsize"`;
	assert refusal(`{"keybinds":[{"keys":"a","text":"x","txt":null}]}`) ==
		`keybinds[0]: unknown field "txt", expected keys, text, action, view and mode`;
	assert refusal(`{"fontSize":"10"}`) == "fontSize must be a number";
	assert refusal(`{"shellIntegration":"no"}`) ==
		"shellIntegration must be true or false";
	assert refusal(`{"copyOnSelect":1}`) == "copyOnSelect must be true or false";
	assert refusal(`{"cursor":{"glitch":"on"}}`) ==
		"cursor.glitch must be true or false";
	assert refusal(`{"cursor":{"dust":-1}}`) ==
		"cursor.dust -1 must be from 0 to 10 particles a line";
	assert refusal(`{"cursor":{"dust":11}}`) ==
		"cursor.dust 11 must be from 0 to 10 particles a line";
	assert refusal(`{"cursor":{"blink":true}}`) ==
		`cursor: unknown field "blink", expected glitch, trail and dust`;
	assert refusal(`{"cursor":true}`) == "cursor must be { glitch, trail, dust }";
	assert refusal(`{"fontSize":0}`) == "fontSize 0 must be from 1 to 255 points";
	assert refusal(`{"fontSize":0.5}`) ==
		"fontSize 0.5 must be from 1 to 255 points";
	assert refusal(`{"fontSize":256}`) ==
		"fontSize 256 must be from 1 to 255 points";
	assert refusal(`{"padding":"6"}`) == "padding must be a number";
	assert refusal(`{"workingDirectory":"projects"}`) ==
		`workingDirectory "projects" must be home, inherit, an absolute path or a path under ~/`;
	assert refusal(`{"background":"#12345"}`) ==
		`background: "#12345" is not a #rrggbb colour`;
	assert refusal(`{"background":"#0aFg10"}`) ==
		`background: "#0aFg10" is not a #rrggbb colour`;
	assert refusal(`{"palette":["#000000","red"]}`) ==
		`palette[1]: "red" is not a #rrggbb colour`;
	assert refusal(`{"keybinds":[{"keys":"shift+entre","text":"x"}]}`) ==
		`keybinds[0]: "shift+entre": "entre" is not a key or modifier name`;
	assert refusal(`{"keybinds":[{"keys":"a","txt":"x"}]}`) ==
		`keybinds[0]: unknown field "txt", expected keys, text, action, view and mode`;
	assert refusal(`{"keybinds":[{"keys":"a"}]}`) ==
		"keybinds[0] must give keys and one of text, action and view";
	assert refusal(
		`{"keybinds":[{"keys":"a","text":"x","action":"close_window"}]}`,
	) ==
		"keybinds[0] gives more than one of text, action and view; a keybind does one";
	assert refusal(
		`{"keybinds":[{"keys":"a","action":"copy","view":"sidebar.refresh"}]}`,
	) ==
		"keybinds[0] gives more than one of text, action and view; a keybind does one";
	assert refusal(`{"keybinds":[{"keys":"a","view":".refresh"}]}`) ==
		`keybinds[0].view: ".refresh" names no view before the dot`;
	assert refusal(`{"keybinds":[{"keys":"a","view":"refresh"}]}`) ==
		`keybinds[0].view: "refresh" must be <view>.<command>, as sidebar.refresh is`;
	assert refusal(`{"keybinds":[{"keys":"a","action":"quit"}]}`) ==
		`keybinds[0].action: "quit" is not an action; ${actionNames()} are`;
	assert refusal(`{"keybinds":[{"keys":"a","text":"x","mode":"Alt"}]}`) ==
		`keybinds[0].mode: "Alt" must be alt or ~alt`;
	assert refusal(`{"scrollback":100001}`) ==
		"scrollback must be a whole number of lines from 0 to 100000";
	assert refusal(`{"scrollback":1.5}`) ==
		"scrollback must be a whole number of lines from 0 to 100000";
	assert refusal(`{"optionAsAlt":"true"}`) ==
		`optionAsAlt: "true" must be neither, left, right or both`;
	assert refusal(`{"optionAsAlt":true}`) == "optionAsAlt must be a string";
	assert refusal("[]") == "config must be an object";
}

test "a padding beyond the cap is refused by name" {
	assert refusal(`{"padding":-1}`) == "padding -1 must be from 0 to 512";
	assert refusal(`{"padding":513}`) == "padding 513 must be from 0 to 512";
	assert refusal(`{"padding":512}`) == "";
}

test "a configured working directory wins, with ~/ under home" {
	const at = (dir: string): string | null => {
		const c = parse(`{"workingDirectory":${JSON.stringify(dir)}}`);
		return c.ok ? c.value.startDirectory(true, "/Users/me") : "refused";
	};
	assert at("home") == "/Users/me";
	assert at("inherit") === null;
	assert at("~/code") == "/Users/me/code";
	assert at("/srv/www") == "/srv/www";
}
