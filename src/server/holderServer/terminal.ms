import { HeldPty } from "../../pty/heldPty";
import { foregroundGroup } from "../../pty/pty";
import { HeldExit } from "../holderProtocol";

when (windows) {
	export const KILL_SIGNAL: int32 = 9;
} else {
	@include("signal.h");

	extern function kill(pid: int32, sig: int32): int32;
	extern const SIGKILL: int32 from "SIGKILL";

	export const KILL_SIGNAL: int32 = SIGKILL;
}

export function heldExit(pane: HeldPty): HeldExit | null {
	const exit = pane.exit();
	if (exit === null) { return null; }
	const signal = exit.signal;
	return {
		code: exit.code,
		signal: signal === null || signal == 0 ? null : signal,
	};
}

// Its program and, when another job holds the terminal, that job too; never a
// program already reaped.
export function signalTerminal(pane: HeldPty, sig: int32): void {
	if (pane.exit() !== null) { return; }
	when (windows) {
		pane.signal(sig);
	} else {
		const pid = pane.pid() as int32;
		if (pid <= 0) { return; }
		const _own = kill(-pid, sig);
		const group = pane.native.foregroundGroup();
		if (group > 0 && group != pid) { const _job = kill(-group, sig); }
	}
}
