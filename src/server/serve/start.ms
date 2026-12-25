@compile("../wake.c");

import { Config, PaneCwd } from "../../config/config";
import { ptySetWake } from "../../pty/nativePty.h";
import { DividerCells, PaneId } from "../../workspace/tree";
import { Workspace, create } from "../../workspace/workspace";
import { FoundHolders } from "../core";
import {
	HolderStart,
	PaneHost,
	adopt,
	dropUnclaimed,
	expect,
	open,
	sweepLater,
} from "../paneHost";
import { MAX_SCREEN_BYTES, MessageKind } from "../protocol";
import {
	TailnetChoice,
	TailnetListen,
	tailnetListen,
	tailnetSelf,
} from "../tailnet";
import {
	CloseReason,
	Connection,
	ListenError,
	listenUnix,
	socketPath,
} from "../transport";
import { serverWake, serverWakeOpen } from "../wake.h";
import { LOCAL, listenTailnet, welcome } from "./admission";
import { broadcast, output, screenReplaced } from "./delivery";
import { kick, room } from "./flow";
import { broadcastLayouts } from "./layouts";
import { exited } from "./lostPanes";
import { reopenKept } from "./restore";
import { Server, ServerSetup, hostOf, log, rectOf } from "./server";
import { stop } from "./shutdown";

const WAKE_READ_BYTES: int32 = 64;
const RESUME_AFTER_MS: int32 = 4000;
const RESTART_AFTER_MS: int32 = 1500;
const NO_HOLDERS: FoundHolders = { links: [], silent: [], gone: [] };

export struct ServeOptions {
	config: Config;
	shellScripts: string | null;
	startIn: string | null;
	dividerCells: DividerCells;
	kept: string;
	login: uint32;
}

function openWake(this s: Server): boolean {
	const fd = serverWakeOpen();
	if (fd < 0) {
		s.log("the pty wake did not open");
		return false;
	}
	const wake = new Connection(fd, WAKE_READ_BYTES);
	s.wake = wake;
	wake.start(
		(chunk: uint8[]): void => {
			s.kick();
		},
		(why: CloseReason): void => {
			if (!s.stopping) {
				s.log(`the pty wake closed: ${why.toString()}`);
			}
		},
	);
	ptySetWake(serverWake);
	return true;
}

function listenRefusal(path: string, e: ListenError): string {
	return match (e) {
		ListenError.AlreadyRunning => `a server already answers at ${path}`,
		ListenError.UnsafeDir => `${path} is not in a directory only this user owns`,
		ListenError.BindFailed => `${path} could not be bound`,
		ListenError.ListenFailed => `${path} could not be listened on`,
	};
}

function openHost(this s: Server, holder: HolderStart | null): void {
	const setup = s.setup;
	s.host = PaneHost.open(setup.launch, {
		output: (
			pane: PaneId,
			seq: int64,
			bytes: Readonly<Span<uint8>>,
			readAt: float64,
		): void => {
			s.output(pane, seq, bytes, readAt);
		},
		exit: (pane: PaneId, code: int32): void => { s.exited(pane, code); },
		failed: (pane: PaneId, failure: string): void => {
			s.log(`pane ${pane as int32}: ${failure}`);
			s.broadcast({ kind: MessageKind.Failed, pane: pane, reason: failure });
		},
		room: (pane: PaneId): boolean => s.room(pane),
		changed: (): void => { s.broadcastLayouts(); },
		replaced: (pane: PaneId): void => {
			s.screenReplaced(pane);
			const rect = s.rectOf(pane);
			if (rect !== null) { s.hostOf().resize(pane, rect.cols, rect.rows); }
		},
	}, holder, setup.kept == "" ? "" : `${setup.kept}.screens`);
}

// With a holder every program runs there and this server owns no PTY, so the
// programs outlive it.
export async function start(
	this typeof Server,
	setup: ServerSetup,
	holder: HolderStart | null = null,
	found: FoundHolders = NO_HOLDERS,
): Promise<Result<Server, string>> {
	const workspace = Workspace.create(setup.dividerCells);
	if (!workspace.ok) {
		return Result.err(`no workspace: ${workspace.error.toString()}`);
	}
	const s = new Server(setup, workspace.value);
	const listening = listenUnix(setup.socket, {
		accepted: (c: Connection): void => { s.welcome(c, LOCAL); },
		failed: (): void => { s.log("the socket stopped accepting"); },
	});
	if (!listening.ok) {
		return Result.err(listenRefusal(setup.socket, listening.error));
	}
	s.listeners.push(listening.value);
	s.serving.push(`unix ${setup.socket}`);
	s.openHost(holder);
	s.hostOf().adopt(found.links);
	s.hostOf().expect(found.silent);
	if (holder === null && !s.openWake()) {
		s.stop(1);
		await s.finished;
		return Result.err("the pty wake did not open");
	}
	await s.reopenKept();
	const dropped = s.hostOf().dropUnclaimed();
	if (dropped > 0) {
		s.log(
			`${dropped} held program(s) no pane of the kept workspace claimed ` +
				"were ended",
		);
	}
	s.hostOf().sweepLater(
		found.gone,
		s.paneIds().map((id: PaneId): uint32 => id as uint32),
	);
	const tailnet = setup.tailnet;
	if (tailnet !== null) { s.listenTailnet(tailnet); }
	s.log(`serving ${setup.socket}`);
	return Result.ok(s);
}

function tailnetOf(
	choice: TailnetChoice | null,
	say: (line: string) => void,
): TailnetListen | null {
	if (choice === null) {
		return null;
	}
	const self = tailnetSelf();
	if (!self.ok) {
		say(`haro server: tailnet off, unix socket only: ${self.error.detail}`);
		return null;
	}
	return tailnetListen(self.value, choice.port, choice.allow);
}

export async function serveOn(
	options: ServeOptions,
	tailnet: TailnetChoice | null,
	log: (line: string) => void,
	holder: HolderStart | null = null,
	found: FoundHolders = NO_HOLDERS,
): Promise<int32> {
	const config = options.config;
	const started = await Server.start({
		launch: {
			command: config.command,
			shellScripts: options.shellScripts,
			startIn: options.startIn,
			originCwd: config.newPaneCwd == PaneCwd.Focused,
		},
		socket: socketPath(),
		dividerCells: options.dividerCells,
		tailnet: tailnetOf(tailnet, log),
		screenLimit: MAX_SCREEN_BYTES,
		log: log,
		kept: options.kept,
		resumeAgents: config.agentResume,
		resumeAfterMs: RESUME_AFTER_MS,
		restartAfterMs: RESTART_AFTER_MS,
		login: options.login,
	}, holder, found);
	if (!started.ok) {
		log(`haro server: ${started.error}`);
		return 1;
	}
	return await started.value.finished;
}
