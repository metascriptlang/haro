when (macos) {
	import { ChildStream, spawn } from "std/process";

	const LAUNCHCTL = "/bin/launchctl";
	const POLL_MS: int32 = 10;

	export async function launchctlWithin(
		args: string[],
		ms: int32,
	): Promise<Result<string, string>> {
		const started = spawn(LAUNCHCTL, args, { mergeStderr: true });
		if (!started.ok) {
			return Result.err(
				`${LAUNCHCTL} ${args[0]}: ${started.error.message}`,
			);
		}
		const child = started.value;
		let said = "";
		const deadline = Date.now() + ms;
		while (true) {
			const chunk = child.read(ChildStream.Stdout, POLL_MS);
			if (chunk.ok) { said += chunk.value.data; }
			const status = child.wait(0);
			if (status.ok) {
				const rest = child.read(ChildStream.Stdout, 0);
				if (rest.ok) { said += rest.value.data; }
				child.close();
				if (status.value.code == 0) { return Result.ok(said); }
				return Result.err(
					`launchctl ${args[0]}: ${said.trim()} (exit ${status.value.code})`,
				);
			}
			if (Date.now() >= deadline) {
				const _killed = child.kill();
				child.close();
				return Result.err(`launchctl ${args[0]} exceeded its deadline`);
			}
			await sleepAsync(POLL_MS);
		}
	}
}
