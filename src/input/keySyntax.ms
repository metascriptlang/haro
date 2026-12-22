import { KeyMod, NO_MODS, modsMask } from "../keys/keys";

export struct Chord {
	code: string;
	mods: BitSet<KeyMod>;
}

const CHORD_MODS: BitSet<KeyMod> = KeyMod.Shift | KeyMod.Ctrl |
	KeyMod.Alt | KeyMod.Super;

export function chordOf(mods: BitSet<KeyMod>): BitSet<KeyMod> {
	return mods.intersection(CHORD_MODS);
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
	"backquote", "backslash", "bracket_left", "bracket_right", "comma", "equal",
	"minus", "period", "quote", "semicolon", "slash", "backspace", "enter",
	"space", "tab", "escape", "delete", "end", "home", "insert", "page_down",
	"page_up", "arrow_down", "arrow_left", "arrow_right", "arrow_up",
	"numpad_add", "numpad_decimal", "numpad_divide", "numpad_enter",
	"numpad_multiply", "numpad_subtract",
];

function pascalCase(snake: string): string {
	let out = "";
	for (const part of snake.split("_")) {
		if (part.length > 0) { out += part[0].toUpperCase() + part.slice(1); }
	}
	return out;
}

function isLetter(name: string): boolean {
	return name.length == 1 && name >= "a" && name <= "z";
}

function isDigit(name: string): boolean {
	return name.length == 1 && name >= "0" && name <= "9";
}

function codeOf(name: string): string | null {
	if (isLetter(name)) { return `Key${name.toUpperCase()}`; }
	if (isDigit(name)) { return `Digit${name}`; }
	if (name.startsWith("key_") && isLetter(name.slice(4))) {
		return codeOf(name.slice(4));
	}
	if (name.startsWith("digit_") && isDigit(name.slice(6))) {
		return codeOf(name.slice(6));
	}
	if (name.startsWith("numpad_") && isDigit(name.slice(7))) {
		return pascalCase(name);
	}
	if (name.length >= 2 && name.length <= 3 && name[0] == "f") {
		const n = name.slice(1).parseInt();
		if (n >= 1 && n <= 24 && `f${n}` == name) { return `F${n}`; }
	}
	return KEY_NAMES.includes(name) ? pascalCase(name) : null;
}

export function chordNamed(keys: string): Result<Chord, string> {
	let mods = NO_MODS;
	let code: string | null = null;
	for (const part of keys.split("+")) {
		const mod = modOf(part);
		if (mod !== null) {
			if (mods.has(mod)) {
				return Result.err(`"${keys}" names ${part} twice`);
			}
			mods = mods.incl(mod);
			continue;
		}
		if (code !== null) {
			return Result.err(`"${keys}" names more than one key`);
		}
		code = codeOf(part);
		if (code === null) {
			return Result.err(
				`"${keys}": "${part}" is not a key or modifier name`,
			);
		}
	}
	if (code === null) { return Result.err(`"${keys}" names no key`); }
	return Result.ok({ code: code, mods: mods });
}

export function snakeCase(pascal: string): string {
	let out = "";
	for (let i = 0; i < pascal.length; i++) {
		const c = pascal[i];
		const upper = c >= "A" && c <= "Z";
		const digit = c >= "0" && c <= "9";
		const after = i > 0 ? pascal[i - 1] : "";
		const afterLetter =
			(after >= "a" && after <= "z") || (after >= "A" && after <= "Z");
		if (i > 0 && (upper || (digit && afterLetter))) { out += "_"; }
		out += c.toLowerCase();
	}
	return out;
}

function keyName(code: string): string {
	if (code.length == 4 && code.startsWith("Key")) {
		return code.slice(3).toLowerCase();
	}
	if (code.length == 6 && code.startsWith("Digit")) { return code.slice(5); }
	if (
		code.length >= 2 &&
		code.length <= 3 &&
		code[0] == "F" &&
		`F${code.slice(1).parseInt()}` == code
	) {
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

function bound(keys: string): string {
	const chord = chordNamed(keys);
	if (!chord.ok) { return chord.error; }
	return `${chord.value.code} ${modsMask(chord.value.mods)}`;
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
	assert bound("shift+entre") ==
		`"shift+entre": "entre" is not a key or modifier name`;
	assert bound("ctrl+ctrl+a") == `"ctrl+ctrl+a" names ctrl twice`;
	assert bound("a+b") == `"a+b" names more than one key`;
	assert bound("ctrl+shift") == `"ctrl+shift" names no key`;
	assert bound("key_5") == `"key_5": "key_5" is not a key or modifier name`;
	assert bound("digit_a") ==
		`"digit_a": "digit_a" is not a key or modifier name`;
	assert !chordNamed("f25").ok;
	assert !chordNamed("f01").ok;
}
