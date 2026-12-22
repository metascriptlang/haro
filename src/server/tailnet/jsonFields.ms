import { JSON, JsonKind, JsonValue } from "std/core/json";
import { TailnetError, TailnetFault, failure } from "./identity";

export function badOutput(detail: string): TailnetError {
	return failure(TailnetFault.BadOutput, detail);
}

export function parsed(
	text: string,
	what: string,
): Result<JsonValue, TailnetError> {
	const value = JSON.parseValue(text);
	if (!value.ok) {
		return Result.err(badOutput(`${what} is not JSON: ${value.error}`));
	}
	return Result.ok(value.value);
}

export function fieldOrNull(
	v: JsonValue,
	path: string,
	name: string,
): Result<JsonValue | null, TailnetError> {
	if (v.kind != JsonKind.Object) {
		return Result.err(badOutput(`${path} is not an object`));
	}
	for (let i = 0; i < v.keys.length; i++) {
		if (v.keys[i] == name) {
			return Result.ok(v.values[i]);
		}
	}
	return Result.ok(null);
}

export function field(
	v: JsonValue,
	path: string,
	name: string,
): Result<JsonValue, TailnetError> {
	const found = try fieldOrNull(v, path, name);
	if (found === null) {
		return Result.err(badOutput(`${path}.${name} is missing`));
	}
	return Result.ok(found);
}

export function text(
	v: JsonValue,
	path: string,
	name: string,
): Result<string, TailnetError> {
	const found = try field(v, path, name);
	if (found.kind != JsonKind.String) {
		return Result.err(badOutput(`${path}.${name} is not a string`));
	}
	return Result.ok(found.strVal);
}

export function textOrEmpty(
	v: JsonValue,
	path: string,
	name: string,
): Result<string, TailnetError> {
	const found = try fieldOrNull(v, path, name);
	if (found === null || found.kind == JsonKind.Null) {
		return Result.ok("");
	}
	if (found.kind != JsonKind.String) {
		return Result.err(badOutput(`${path}.${name} is not a string`));
	}
	return Result.ok(found.strVal);
}

export function integer(
	v: JsonValue,
	path: string,
	name: string,
): Result<int64, TailnetError> {
	const found = try field(v, path, name);
	if (found.kind != JsonKind.Int) {
		return Result.err(badOutput(`${path}.${name} is not an integer`));
	}
	return Result.ok(found.intVal);
}

export function flag(
	v: JsonValue,
	path: string,
	name: string,
): Result<boolean, TailnetError> {
	const found = try field(v, path, name);
	if (found.kind != JsonKind.Bool) {
		return Result.err(badOutput(`${path}.${name} is not true or false`));
	}
	return Result.ok(found.boolVal);
}

export function textList(
	v: JsonValue,
	path: string,
	name: string,
): Result<Vec<string>, TailnetError> {
	const found = try field(v, path, name);
	if (found.kind != JsonKind.Array) {
		return Result.err(badOutput(`${path}.${name} is not a list`));
	}
	let out: Vec<string> = [];
	for (const item of found.items) {
		if (item.kind != JsonKind.String) {
			return Result.err(badOutput(`${path}.${name} holds a non-string`));
		}
		out.push(item.strVal);
	}
	return Result.ok(out);
}
