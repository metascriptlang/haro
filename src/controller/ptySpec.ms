import { exists } from "std/fs";
import { execPath } from "std/process";
import {
	NativePty,
	open as openNative,
	toPty as asNativePty,
} from "../pty/pty";
import { RemotePty, asPty } from "../pty/remote";
import { Replay, ofText, toPty } from "../pty/replay";
import { Pty, PtyError } from "../pty/transport";
import { localServerPath } from "../server/paths";
import { OpenPty } from "./term";

export struct PtySpec {
	command: string;
	cwd: string | null;
	recording: string | null;
	shellScripts: string | null;
	paneId: int32 | null;
}

export const PANE_ID_ENV = "HARO_PANE_ID";
export const SERVER_BIN_ENV = "HARO_SERVER_BIN";

export function paneEnv(paneId: int32 | null): string[] {
	if (paneId === null) { return []; }
	const installed = localServerPath();
	const server = exists(installed) ? installed : execPath;
	return [`${PANE_ID_ENV}=${paneId}`, `${SERVER_BIN_ENV}=${server}`];
}

export class Spawned { id: int32 = -1; }

export function openerOf(this spec: PtySpec, spawned: Spawned): OpenPty {
	const recording = spec.recording;
	if (recording !== null) {
		const replay = Replay.ofText(recording);
		return (cols: int32, rows: int32): Result<Pty, PtyError> => {
			return Result.ok(replay.toPty());
		};
	}
	const command = spec.command;
	const cwd = spec.cwd;
	const scripts = spec.shellScripts;
	const given = paneEnv(spec.paneId);
	return (
		cols: int32,
		rows: int32,
		cellWidth: int32,
		cellHeight: int32,
	): Result<Pty, PtyError> => {
		const opened = try NativePty.open(
			command,
			cols,
			rows,
			cwd,
			cellWidth,
			cellHeight,
			scripts,
			given,
		);
		spawned.id = opened.id;
		return Result.ok(opened.asNativePty());
	};
}

export function openerOf(this remote: RemotePty): OpenPty {
	return (cols: int32, rows: int32): Result<Pty, PtyError> => {
		return Result.ok(remote.asPty());
	};
}
