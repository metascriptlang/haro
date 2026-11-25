import { ChildStream, spawn } from "std/process/child";

const LONG_RUN_MS = 3600000;

export function ran(program: string, args: string[], cwd: string = ""): string {
	const started = spawn(program, args, { mergeStderr: true, cwd });
	if (!started.ok) { throw new Error(`${program}: ${started.error.message}`); }
	const child = started.value;
	let out = "";
	while (true) {
		const got = child.read(ChildStream.Stdout, LONG_RUN_MS);
		if (!got.ok || got.value.ended) { break; }
		out += got.value.data;
	}
	const status = child.wait(LONG_RUN_MS);
	if (!status.ok || status.value.code != 0) { throw new Error(`${program} ${args.join(" ")} failed: ${out.trim()}`); }
	return out;
}

export function runs(program: string): boolean {
	const started = spawn(program, ["version"]);
	if (!started.ok) { return false; }
	const _done = started.value.wait(LONG_RUN_MS);
	return true;
}

export function lines(out: string): string[] {
	return out.split("\n").map((l: string): string => l.trim()).filter((l: string): boolean => l != "");
}
