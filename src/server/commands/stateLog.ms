import { exists, fileSize, rename } from "std/fs";
import { join } from "std/fs/path";
import { Invocation } from "../cli";
import { stamped } from "../logTime";
import { stateDir } from "../statePaths";

const LOG_NAME = "server.log";
const LOG_ROTATE_BYTES: float64 = 8 * 1024 * 1024;

export function say(line: string): void {
	console.log(line);
}

export function logged(line: string): void {
	console.error(stamped(line));
}

export function stateDirOf(inv: Invocation): string {
	return inv.stateDir ?? stateDir();
}

export function logIn(dir: string): string {
	return join(dir, LOG_NAME);
}

export function rotated(log: string): void {
	if (exists(log) && fileSize(log) > LOG_ROTATE_BYTES) {
		const _moved = rename(log, `${log}.1`);
	}
}

export function lastLines(text: string, count: int32): string {
	const lines = text.trimEnd().split("\n");
	return lines.slice(Math.max(0, lines.length - count)).join("\n");
}
