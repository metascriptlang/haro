import { join } from "std/fs/path";
import { dialUnix } from "../../client/connect";
import { startFake } from "../../client/fakeServer";
import { Linked } from "../../client/link";
import { ScreenFormat } from "../../server/protocol";
import { writeText } from "../../vt/vt";
import { PaneId } from "../../workspace/tree";
import { CommandKind } from "../../workspace/workspace";
import { connectAndAttach } from "../launch/attach";
import { hasFlag } from "../launch/flags";
import { HaroApp } from "../launch/haroApp";
import { NO_SHELL, Server, openWindow } from "../launch/openWindow";
import { fail } from "../launch/report";
import { RunningPane } from "../panes";
import { PaneStarted, WorkspaceView, quit } from "../workspaceView";
import { smokeAttach } from "./attach";
import { smokeHosts } from "./hosts";
import { smokePanes } from "./panes";
import { PrivateServer, privateServer } from "./privateServer";
import { smoke, smokeFlood, smokeTyping } from "./shell";

const WINDOW_SMOKES: string[] = [
	"--smoke",
	"--smoke-panes",
	"--typing",
	"--flood",
];

export function asksWindowSmoke(): boolean {
	return WINDOW_SMOKES.some((flag: string): boolean => hasFlag(flag));
}

export function startSmokes(app: HaroApp, stop: () => void): PaneStarted {
	return (v: WorkspaceView, first: RunningPane): void => {
		const io = first.model.io;
		const rows = first.model.view;
		const quit = (): void => {
			stop();
			const _quit = v.quit();
		};
		if (hasFlag("--smoke")) {
			smoke(io, rows, quit);
		}
		if (hasFlag("--flood")) {
			smokeFlood(io, rows, app.frames.pace, quit);
		}
		if (hasFlag("--typing")) {
			smokeTyping(io, quit);
		}
		if (hasFlag("--smoke-panes")) {
			const _s = smokePanes(v, stop);
		}
	};
}

function servedBy(server: PrivateServer): Server {
	return { linked: server.first, dial: null, label: "", remotes: false };
}

export async function runWindowSmoke(app: HaroApp): Promise<int32> {
	const server = await privateServer("smoke");
	const code = await openWindow(
		app,
		NO_SHELL,
		startSmokes(app, server.stop),
		servedBy(server),
	);
	server.stop();
	return code;
}

export async function runAttachSmoke(app: HaroApp): Promise<int32> {
	const server = await privateServer("smoke-attach");
	const reconnect = (): Promise<Result<Linked, string>> =>
		connectAndAttach(server.path);
	const code = await openWindow(
		app,
		NO_SHELL,
		(v: WorkspaceView, first: RunningPane): void => {
			const _s = smokeAttach(v, reconnect, server.stop);
		},
		servedBy(server),
	);
	server.stop();
	return code;
}

export async function runHostsSmoke(app: HaroApp): Promise<int32> {
	const server = await privateServer("smoke-hosts");
	const remotePath = join(server.dir, "remote.sock");
	const started = startFake(remotePath, ScreenFormat.Native);
	if (!started.ok) {
		fail(
			"smoke-hosts: the fake remote did not listen: " +
				started.error.toString(),
		);
	}
	const fake = started.value;
	const _tab = fake.apply({ kind: CommandKind.NewTab });
	fake.paneOf(1 as PaneId)?.vt.writeText("remote-marker\r\n");
	const stop = (): void => {
		fake.close();
		server.stop();
	};
	const code = await openWindow(
		app,
		NO_SHELL,
		(v: WorkspaceView, first: RunningPane): void => {
			const _s = smokeHosts(v, fake, dialUnix(remotePath), stop);
		},
		servedBy(server),
	);
	stop();
	return code;
}
