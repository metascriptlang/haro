import { JSON, JsonKind, JsonValue } from "std/core/json";
import { isAbsolute } from "std/fs/path";
import { checkPlayable } from "../../../ion/src/audioFormat";
import { destinationOf } from "../client/destination";
import { viewCommandNamed } from "../command/command";
import { Predicting } from "../controller/predict";
import {
	Action,
	Keybind,
	Screen,
	actionNamed,
	actionNames,
	keybind,
} from "../input/bindings";
import { OptionAsAlt } from "../keys/keys";
import { Rgb } from "../vt/vt";
import {
	Config,
	CursorEffects,
	DividerStyle,
	MAX_FONT_SIZE,
	MAX_SIDEBAR_WIDTH,
	MIN_FONT_SIZE,
	PaneCwd,
	PaneTitle,
	RemoteHost,
	SidebarSide,
	StartDir,
	StartKind,
	defaults,
} from "./config";
import {
	readArray,
	readBool,
	readColor,
	readEach,
	readRange,
	readString,
	readWhole,
} from "./readers";

const PALETTE_SIZE: int32 = 256;
const MAX_SCROLLBACK: int64 = 100000;
const MAX_PADDING: float64 = 512;
const MAX_CURSOR_DUST: float64 = 10;
const MAX_PANE_GAP: float64 = 64;
const MAX_PANE_RESIZE_STEP: int64 = 1000;
const MIN_SIDEBAR_WIDTH: int64 = 8;
const MAX_PORT: int64 = 65535;

function readFamilies(v: JsonValue, key: string): Result<Vec<string>, string> {
	if (v.kind == JsonKind.String) {
		return Result.ok([v.strVal]);
	}
	if (v.kind != JsonKind.Array) {
		return Result.err(`${key} must be a family name or a list of them`);
	}
	return readEach(v.items, key, readString);
}

function readFontSize(v: JsonValue, key: string): Result<float64, string> {
	return readRange(v, key, MIN_FONT_SIZE, MAX_FONT_SIZE, "points");
}

function readPadding(v: JsonValue, key: string): Result<float64, string> {
	return readRange(v, key, 0, MAX_PADDING);
}

function readPaneGap(v: JsonValue, key: string): Result<float64, string> {
	return readRange(v, key, 0, MAX_PANE_GAP, "pixels");
}

function readScrollback(v: JsonValue, key: string): Result<int64, string> {
	return readWhole(v, key, 0, MAX_SCROLLBACK, "lines");
}

function readResizeStep(v: JsonValue, key: string): Result<int64, string> {
	return readWhole(v, key, 1, MAX_PANE_RESIZE_STEP, "cells");
}

function readSidebarWidth(
	v: JsonValue,
	key: string,
): Result<int64 | null, string> {
	const cols: int64 | null =
		try readWhole(v, key, MIN_SIDEBAR_WIDTH, MAX_SIDEBAR_WIDTH, "cells");
	return Result.ok(cols);
}

function readPort(v: JsonValue, key: string): Result<int32, string> {
	if (v.kind != JsonKind.Int || v.intVal < 1 || v.intVal > MAX_PORT) {
		return Result.err(`${key} must be a port from 1 to ${MAX_PORT}`);
	}
	return Result.ok(v.intVal as int32);
}

function readPalette(v: JsonValue, key: string): Result<Vec<Rgb>, string> {
	const list = try readArray(v, key);
	if (list.length > PALETTE_SIZE) {
		return Result.err(
			`${key} has ${list.length} colours, at most ${PALETTE_SIZE}`,
		);
	}
	return readEach(list, key, readColor);
}

function readLineColor(v: JsonValue, key: string): Result<Rgb | null, string> {
	const colour: Rgb | null = try readColor(v, key);
	return Result.ok(colour);
}

function readSoundFile(
	v: JsonValue,
	key: string,
): Result<string | null, string> {
	const text = try readString(v, key);
	if (!text.startsWith("~/") && !isAbsolute(text)) {
		return Result.err(
			`${key} "${text}" must be an absolute path or a path under ~/`,
		);
	}
	const played = checkPlayable(text);
	return played.ok ? Result.ok(text) : Result.err(`${key}: ${played.error}`);
}

function readStartDir(
	v: JsonValue,
	key: string,
): Result<StartDir | null, string> {
	const text = try readString(v, key);
	if (text.startsWith("~/") || isAbsolute(text)) {
		return Result.ok({ kind: StartKind.Path, path: text });
	}
	return match (text) {
		"inherit" => Result.ok({ kind: StartKind.Inherit }),
		"home" => Result.ok({ kind: StartKind.Home }),
		_ => Result.err(
			`${key} "${text}" must be home, inherit, an absolute path ` +
				"or a path under ~/",
		),
	};
}

function readOptionAsAlt(
	v: JsonValue,
	key: string,
): Result<OptionAsAlt, string> {
	const name = try readString(v, key);
	return match (name) {
		"neither" => Result.ok(OptionAsAlt.Neither),
		"left" => Result.ok(OptionAsAlt.Left),
		"right" => Result.ok(OptionAsAlt.Right),
		"both" => Result.ok(OptionAsAlt.Both),
		_ => Result.err(`${key}: "${name}" must be neither, left, right or both`),
	};
}

function readDividerStyle(
	v: JsonValue,
	key: string,
): Result<DividerStyle, string> {
	const name = try readString(v, key);
	return match (name) {
		"cell" => Result.ok(DividerStyle.Cell),
		"line" => Result.ok(DividerStyle.Line),
		_ => Result.err(`${key}: "${name}" must be cell or line`),
	};
}

function readPaneTitle(v: JsonValue, key: string): Result<PaneTitle, string> {
	const name = try readString(v, key);
	return match (name) {
		"border" => Result.ok(PaneTitle.Border),
		"none" => Result.ok(PaneTitle.None),
		_ => Result.err(`${key}: "${name}" must be border or none`),
	};
}

function readSidebarSide(
	v: JsonValue,
	key: string,
): Result<SidebarSide, string> {
	const name = try readString(v, key);
	return match (name) {
		"left" => Result.ok(SidebarSide.Left),
		"right" => Result.ok(SidebarSide.Right),
		_ => Result.err(`${key}: "${name}" must be left or right`),
	};
}

function readPredicting(v: JsonValue, key: string): Result<Predicting, string> {
	const name = try readString(v, key);
	return match (name) {
		"auto" => Result.ok(Predicting.Auto),
		"on" => Result.ok(Predicting.On),
		"off" => Result.ok(Predicting.Off),
		_ => Result.err(`${key}: "${name}" must be auto, on or off`),
	};
}

function readPaneCwd(v: JsonValue, key: string): Result<PaneCwd, string> {
	const name = try readString(v, key);
	return match (name) {
		"focused" => Result.ok(PaneCwd.Focused),
		"start" => Result.ok(PaneCwd.Start),
		_ => Result.err(`${key}: "${name}" must be focused or start`),
	};
}

function readScreen(v: JsonValue, key: string): Result<Screen, string> {
	const name = try readString(v, key);
	return match (name) {
		"alt" => Result.ok(Screen.Alternate),
		"~alt" => Result.ok(Screen.Primary),
		_ => Result.err(`${key}: "${name}" must be alt or ~alt`),
	};
}

function readAction(v: JsonValue, key: string): Result<Action, string> {
	const name = try readString(v, key);
	const action = actionNamed(name);
	if (action === null) {
		return Result.err(
			`${key}: "${name}" is not an action; ${actionNames()} are`,
		);
	}
	return Result.ok(action);
}

function readViewCommand(v: JsonValue, key: string): Result<string, string> {
	const name = try readString(v, key);
	const named = viewCommandNamed(name);
	if (!named.ok) {
		return Result.err(`${key}: ${named.error}`);
	}
	if (named.value === null) {
		return Result.err(
			`${key}: "${name}" must be <view>.<command>, as sidebar.refresh is`,
		);
	}
	return Result.ok(name);
}

function readKeybind(v: JsonValue, key: string): Result<Keybind, string> {
	if (v.kind != JsonKind.Object) {
		return Result.err(
			`${key} must be { keys, text }, { keys, action } or { keys, view }`,
		);
	}
	let keys: string | null = null;
	let sends: string | null = null;
	let action: Action | null = null;
	let view: string | null = null;
	let screen = Screen.Any;
	for (let i = 0; i < v.keys.length; i++) {
		const name = v.keys[i];
		const value = v.values[i];
		const given = value.kind != JsonKind.Null;
		const at = `${key}.${name}`;
		match (name) {
			"keys" => {
				if (given) {
					keys = try readString(value, at);
				}
			},
			"text" => {
				if (given) {
					sends = try readString(value, at);
				}
			},
			"action" => {
				if (given) {
					action = try readAction(value, at);
				}
			},
			"view" => {
				if (given) {
					view = try readViewCommand(value, at);
				}
			},
			"mode" => {
				if (given) {
					screen = try readScreen(value, at);
				}
			},
			_ => {
				return Result.err(
					`${key}: unknown field "${name}", ` +
						"expected keys, text, action, view and mode",
				);
			},
		};
	}
	const does =
		(sends !== null ? 1 : 0) +
		(action !== null ? 1 : 0) +
		(view !== null ? 1 : 0);
	if (does > 1) {
		return Result.err(
			`${key} gives more than one of text, action and view; ` +
				"a keybind does one",
		);
	}
	if (keys === null || does == 0) {
		return Result.err(`${key} must give keys and one of text, action and view`);
	}
	const bound =
		view !== null
			? keybind(keys, view, Action.ViewCommand, screen)
			: keybind(keys, sends ?? "", action ?? Action.SendText, screen);
	if (!bound.ok) {
		return Result.err(`${key}: ${bound.error}`);
	}
	return Result.ok(bound.value);
}

function readKeybinds(v: JsonValue, key: string): Result<Vec<Keybind>, string> {
	return readEach(try readArray(v, key), key, readKeybind);
}

function readCursor(v: JsonValue, key: string): Result<CursorEffects, string> {
	if (v.kind != JsonKind.Object) {
		return Result.err(`${key} must be { glitch, trail, dust }`);
	}
	let effects = defaults().cursor;
	for (let i = 0; i < v.keys.length; i++) {
		const name = v.keys[i];
		const value = v.values[i];
		if (value.kind == JsonKind.Null) {
			continue;
		}
		const at = `${key}.${name}`;
		match (name) {
			"glitch" => {
				effects.glitch = try readBool(value, at);
			},
			"trail" => {
				effects.trail = try readBool(value, at);
			},
			"dust" => {
				effects.dust = try readRange(
					value,
					at,
					0,
					MAX_CURSOR_DUST,
					"particles a line",
				);
			},
			_ => {
				return Result.err(
					`${key}: unknown field "${name}", expected glitch, trail and dust`,
				);
			},
		};
	}
	return Result.ok(effects);
}

function readAddress(v: JsonValue, key: string): Result<string, string> {
	const parsed = destinationOf(try readString(v, key));
	if (!parsed.ok) {
		return Result.err(`${key}: ${parsed.error}`);
	}
	return Result.ok(parsed.value);
}

function readRemoteHost(v: JsonValue, key: string): Result<RemoteHost, string> {
	if (v.kind != JsonKind.Object) {
		return Result.err(`${key} must be { label, address }`);
	}
	let label: string | null = null;
	let address: string | null = null;
	for (let i = 0; i < v.keys.length; i++) {
		const name = v.keys[i];
		const value = v.values[i];
		if (value.kind == JsonKind.Null) {
			continue;
		}
		match (name) {
			"label" => {
				label = try readString(value, `${key}.label`);
			},
			"address" => {
				address = try readAddress(value, `${key}.address`);
			},
			_ => {
				return Result.err(
					`${key}: unknown field "${name}", expected label and address`,
				);
			},
		};
	}
	if (label === null || label == "" || address === null) {
		return Result.err(`${key} must give a label and an address`);
	}
	return Result.ok({ label: label, address: address });
}

function readRemoteHosts(
	v: JsonValue,
	key: string,
): Result<Vec<RemoteHost>, string> {
	const hosts = try readEach(try readArray(v, key), key, readRemoteHost);
	for (let i = 0; i < hosts.length; i++) {
		const label = hosts[i].label;
		for (let j = 0; j < i; j++) {
			if (label == hosts[j].label) {
				return Result.err(
					`${key}[${i}]: the label "${label}" is taken by ${key}[${j}]`,
				);
			}
		}
	}
	return Result.ok(hosts);
}

function given<T>(
	v: JsonValue,
	key: string,
	was: T,
	read: (v: JsonValue, key: string) => Result<T, string>,
): Result<T, string> {
	return v.kind == JsonKind.Null ? Result.ok(was) : read(v, key);
}

function readField(
	ref c: Config,
	key: string,
	v: JsonValue,
): Result<void, string> {
	match (key) {
		"fontFamily" => {
			c.fontFamily = try given(v, key, c.fontFamily, readFamilies);
		},
		"fontSize" => {
			c.fontSize = try given(v, key, c.fontSize, readFontSize);
		},
		"padding" => {
			c.padding = try given(v, key, c.padding, readPadding);
		},
		"command" => {
			c.command = try given(v, key, c.command, readString);
		},
		"shellIntegration" => {
			c.shellIntegration = try given(v, key, c.shellIntegration, readBool);
		},
		"copyOnSelect" => {
			c.copyOnSelect = try given(v, key, c.copyOnSelect, readBool);
		},
		"cursor" => {
			c.cursor = try given(v, key, c.cursor, readCursor);
		},
		"workingDirectory" => {
			c.workingDirectory = try given(v, key, c.workingDirectory, readStartDir);
		},
		"scrollback" => {
			c.scrollback = try given(v, key, c.scrollback, readScrollback);
		},
		"foreground" => {
			c.foreground = try given(v, key, c.foreground, readColor);
		},
		"background" => {
			c.background = try given(v, key, c.background, readColor);
		},
		"palette" => {
			c.palette = try given(v, key, c.palette, readPalette);
		},
		"keybinds" => {
			c.keybinds = try given(v, key, c.keybinds, readKeybinds);
		},
		"optionAsAlt" => {
			c.optionAsAlt = try given(v, key, c.optionAsAlt, readOptionAsAlt);
		},
		"dividerStyle" => {
			c.dividerStyle = try given(v, key, c.dividerStyle, readDividerStyle);
		},
		"dividerColor" => {
			c.dividerColor = try given(v, key, c.dividerColor, readLineColor);
		},
		"focusedDividerColor" => {
			c.focusedDividerColor = try given(
				v,
				key,
				c.focusedDividerColor,
				readLineColor,
			);
		},
		"paneGap" => {
			c.paneGap = try given(v, key, c.paneGap, readPaneGap);
		},
		"paneTitle" => {
			c.paneTitle = try given(v, key, c.paneTitle, readPaneTitle);
		},
		"paneResizeStep" => {
			c.paneResizeStep = try given(v, key, c.paneResizeStep, readResizeStep);
		},
		"sidebarPosition" => {
			c.sidebarPosition = try given(v, key, c.sidebarPosition, readSidebarSide);
		},
		"sidebarVisible" => {
			c.sidebarVisible = try given(v, key, c.sidebarVisible, readBool);
		},
		"sidebarWidth" => {
			c.sidebarWidth = try given(v, key, c.sidebarWidth, readSidebarWidth);
		},
		"confirmClose" => {
			c.confirmClose = try given(v, key, c.confirmClose, readBool);
		},
		"agentResume" => {
			c.agentResume = try given(v, key, c.agentResume, readBool);
		},
		"agentSound" => {
			c.agentSound = try given(v, key, c.agentSound, readBool);
		},
		"agentSoundFile" => {
			c.agentSoundFile = try given(v, key, c.agentSoundFile, readSoundFile);
		},
		"newPaneCwd" => {
			c.newPaneCwd = try given(v, key, c.newPaneCwd, readPaneCwd);
		},
		"serverTailnet" => {
			c.serverTailnet = try given(v, key, c.serverTailnet, readBool);
		},
		"serverTailnetPort" => {
			c.serverTailnetPort = try given(v, key, c.serverTailnetPort, readPort);
		},
		"remoteHosts" => {
			c.remoteHosts = try given(v, key, c.remoteHosts, readRemoteHosts);
		},
		"remotePrediction" => {
			c.remotePrediction = try given(
				v,
				key,
				c.remotePrediction,
				readPredicting,
			);
		},
		_ => {
			return Result.err(`unknown config field "${key}"`);
		},
	};
	return Result.ok(null);
}

export function parse(json: string): Result<Config, string> {
	const parsed = JSON.parseValue(json);
	if (!parsed.ok) {
		return Result.err(`the config is not JSON: ${parsed.error}`);
	}
	const root = parsed.value;
	if (root.kind != JsonKind.Object) {
		return Result.err("config must be an object");
	}
	let c = defaults();
	for (let i = 0; i < root.keys.length; i++) {
		try readField(c, root.keys[i], root.values[i]);
	}
	return Result.ok(c);
}
