import { JsonKind, JsonValue } from "std/core/json";
import { Rgb } from "../vt/vt";

export function readString(v: JsonValue, key: string): Result<string, string> {
	if (v.kind != JsonKind.String) {
		return Result.err(`${key} must be a string`);
	}
	return Result.ok(v.strVal);
}

export function readNumber(v: JsonValue, key: string): Result<float64, string> {
	return match (v.kind) {
		JsonKind.Number | JsonKind.Int => Result.ok(v.asNumber()),
		_ => Result.err(`${key} must be a number`),
	};
}

export function readRange(
	v: JsonValue,
	key: string,
	min: float64,
	max: float64,
	unit: string = "",
): Result<float64, string> {
	const n = try readNumber(v, key);
	if (n < min || n > max) {
		const named = unit == "" ? "" : ` ${unit}`;
		return Result.err(`${key} ${n} must be from ${min} to ${max}${named}`);
	}
	return Result.ok(n);
}

export function readWhole(
	v: JsonValue,
	key: string,
	min: int64,
	max: int64,
	unit: string,
): Result<int64, string> {
	if (v.kind != JsonKind.Int || v.intVal < min || v.intVal > max) {
		return Result.err(
			`${key} must be a whole number of ${unit} from ${min} to ${max}`,
		);
	}
	return Result.ok(v.intVal);
}

export function readBool(v: JsonValue, key: string): Result<boolean, string> {
	if (v.kind != JsonKind.Bool) {
		return Result.err(`${key} must be true or false`);
	}
	return Result.ok(v.boolVal);
}

export function readArray(
	v: JsonValue,
	key: string,
): Result<JsonValue[], string> {
	if (v.kind != JsonKind.Array) {
		return Result.err(`${key} must be an array`);
	}
	return Result.ok(v.items);
}

export function readEach<T>(
	items: JsonValue[],
	key: string,
	read: (v: JsonValue, key: string) => Result<T, string>,
): Result<Vec<T>, string> {
	let out: Vec<T> = [];
	for (let n = 0; n < items.length; n++) {
		out.push(try read(items[n], `${key}[${n}]`));
	}
	return Result.ok(out);
}

function hexDigit(code: int32): int32 | null {
	if (code >= "0".code && code <= "9".code) {
		return code - "0".code;
	}
	if (code >= "a".code && code <= "f".code) {
		return code - "a".code + 10;
	}
	if (code >= "A".code && code <= "F".code) {
		return code - "A".code + 10;
	}
	return null;
}

function channelAt(text: string, at: int32): uint8 | null {
	const high = hexDigit(text.charCodeAt(at));
	const low = hexDigit(text.charCodeAt(at + 1));
	return high === null || low === null ? null : (high * 16 + low) as uint8;
}

export function rgbOf(text: string, key: string): Result<Rgb, string> {
	const notColour = `${key}: "${text}" is not a #rrggbb colour`;
	if (text.length != 7 || text[0] != "#") {
		return Result.err(notColour);
	}
	const r = channelAt(text, 1);
	const g = channelAt(text, 3);
	const b = channelAt(text, 5);
	if (r === null || g === null || b === null) {
		return Result.err(notColour);
	}
	return Result.ok({ r: r, g: g, b: b });
}

export function readColor(v: JsonValue, key: string): Result<Rgb, string> {
	return rgbOf(try readString(v, key), key);
}
