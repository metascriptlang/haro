import { readFile } from "std/fs";
import { homeDir } from "std/os";
import { argv } from "std/process";
import { resourcePath } from "../../../../ion/src/index";
import { connectLocal, dialLocal } from "../../client/connect";
import { Failure, Linked } from "../../client/link";
import { sshDial } from "../../client/ssh";
import {
	answeringPid,
	otherVersion,
	otherVersionAdvice,
} from "../../server/control";
import { Connection, socketPath } from "../../server/transport";
import { shellScripts, startIn } from "../configWatch";
import { RunningPane } from "../panes";
import { smokeReplay } from "../smoke/shell";
import { startSmokes } from "../smoke/run";
import { WorkspaceView, quit } from "../workspaceView";
import { attachAt } from "./attach";
import { hasFlag } from "./flags";
import { HaroApp } from "./haroApp";
import { NO_SHELL, openWindow } from "./openWindow";
import { fail, failVisibly } from "./report";

when (!windows) {
	import { env } from "std/process";
}

when (macos) {
	@include("unistd.h");

	extern function getppid(): int32;
}

function probableCli(): boolean {
	when (windows) {
		return false;
	} else {
		when (macos) {
			if (getppid() == 1) { return false; }
		}
		return (env.get("TERM_PROGRAM") ?? "") != "" || argv.length > 1;
	}
}

function ignoreStart(v: WorkspaceView, first: RunningPane): void {}

export async function runShell(app: HaroApp, command: string): Promise<int32> {
	return await openWindow(
		app,
		{
			command,
			startIn: app.config.startIn(probableCli(), homeDir()),
			scripts: app.config.shellScripts(),
			recording: null,
		},
		startSmokes(app, (): void => {}),
	);
}

export async function runReplay(app: HaroApp, path: string): Promise<int32> {
	const recording = readFile(path);
	if (!recording.ok) {
		fail(`the recording ${path} did not read`);
	}
	return await openWindow(
		app,
		{
			command: "",
			startIn: null,
			scripts: null,
			recording: recording.value,
		},
		(v: WorkspaceView, first: RunningPane): void => {
			if (!hasFlag("--smoke")) {
				return;
			}
			smokeReplay(first.model.view, (): void => {
				const _quit = v.quit();
			});
		},
	);
}

async function attachVisibly(
	connection: Connection,
	path: string,
): Promise<Linked> {
	const got = await attachAt(connection, path);
	if (got.ok) {
		return got.value;
	}
	const refused = got.error;
	if (refused.failure == Failure.Refused) {
		failVisibly(
			await otherVersion(path) ?? otherVersionAdvice(path, refused.why, null),
		);
	}
	failVisibly(`Haro could not attach to its server at ${path}: ${refused.why}`);
}

export async function runClient(app: HaroApp): Promise<int32> {
	const path = socketPath();
	const bundled = resourcePath() != "";
	const answers = await answeringPid(path) !== null;
	const connected = answers ? await connectLocal(path, bundled) : null;
	return await openWindow(app, NO_SHELL, ignoreStart, {
		linked: connected !== null && connected.ok
			? await attachVisibly(connected.value, path) : null,
		dial: dialLocal(path, bundled),
		label: "",
		remotes: true,
	});
}

export async function runRemote(
	app: HaroApp,
	destination: string,
): Promise<int32> {
	return await openWindow(app, NO_SHELL, ignoreStart, {
		linked: null,
		dial: sshDial(destination),
		label: destination,
		remotes: false,
	});
}
