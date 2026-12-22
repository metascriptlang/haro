import { argv } from "std/process";

export function flagValue(flag: string): string | null {
	for (let i = 1; i + 1 < argv.length; i++) {
		if (argv[i] == flag) {
			return argv[i + 1];
		}
	}
	return null;
}

export function hasFlag(flag: string): boolean {
	return argv.includes(flag);
}
