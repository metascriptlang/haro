import { argv } from "std/process";

export function hasFlag(flag: string): boolean {
	for (let i = 1; i < argv.length; i++) {
		if (argv[i] == flag) { return true; }
	}
	return false;
}

export function argAfter(flag: string, at: int32): string | null {
	for (let i = 1; i + at < argv.length; i++) {
		if (argv[i] == flag) { return argv[i + at]; }
	}
	return null;
}

export function flagNumber(flag: string, fallback: float64): float64 {
	const given = argAfter(flag, 1);
	return given === null ? fallback : parseFloat(given);
}
