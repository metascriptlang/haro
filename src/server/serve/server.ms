import { vtBuild } from "../../vt/vt";
import { PaneContext } from "../../workspace/paneContext";
import { CellRect, DividerCells, PaneId, panes } from "../../workspace/tree";
import { Workspace, layout, sessionWith } from "../../workspace/workspace";
import { HostLaunch, PaneHost, contexts } from "../paneHost";
import { ResumeRecord } from "../resume";
import { TailnetListen } from "../tailnet";
import { Trace, tracing } from "../trace";
import { Connection, Listener } from "../transport";
import { Client } from "./client";

const DEFAULT_COLS: int32 = 80;
const DEFAULT_ROWS: int32 = 24;
const JUMP_BYTES: int64 = 8 * 1024 * 1024;
const PACE_MS: float64 = 8;

export struct ServerSetup {
	launch: HostLaunch;
	socket: string;
	dividerCells: DividerCells;
	tailnet: TailnetListen | null;
	screenLimit: int32;
	log: (line: string) => void;
	kept: string;
	resumeAgents: boolean;
	resumeAfterMs: int32;
	restartAfterMs: int32;
	login: uint32;
}

export struct Typed {
	pane: PaneId;
	at: float64;
}

struct PaneExit {
	pane: PaneId;
	code: int32;
}

export struct LostPane {
	pane: PaneId;
	step: int32;
	startedAt: float64;
}

function settle(code: int32): void {}

export class Server {
	readonly setup: ServerSetup;
	readonly vtBuild: string;
	workspace: Workspace;
	host: PaneHost | null = null;
	clients: Client[] = [];
	admitting: Connection[] = [];
	listeners: Listener[] = [];
	serving: string[] = [];
	wake: Connection | null = null;
	jumpBytes: int64 = JUMP_BYTES;
	paceCapMs: float64 = PACE_MS;
	packing: boolean = true;
	inputsHeld: int32 = 0;
	cols: int32 = DEFAULT_COLS;
	rows: int32 = DEFAULT_ROWS;
	jobs: (() => Promise<void>)[] = [];
	typed: Typed[] = [];
	keeping: number | null = null;
	resumes: ResumeRecord[] = [];
	emptied: boolean = false;
	unseen: PaneId[] = [];
	working: boolean = false;
	recheckQueued: boolean = false;
	exits: PaneExit[] = [];
	lost: LostPane[] = [];
	stopping: boolean = false;
	restarting: boolean = false;
	pausing: boolean = false;
	resolve: (code: int32) => void = settle;
	readonly trace: Trace | null = tracing();
	readonly finished: Promise<int32>;

	constructor(setup: ServerSetup, workspace: Workspace) {
		this.setup = setup;
		this.vtBuild = vtBuild();
		this.workspace = workspace;
		this.finished = new Promise<int32>(
			(resolve: (code: int32) => void): void => {
				this.resolve = resolve;
			},
		);
	}
}

export function log(this s: Server, line: string): void {
	s.setup.log(`haro server: ${line}`);
}

export function hostOf(this s: Server): PaneHost {
	const host = s.host;
	if (host === null) {
		throw new Error("haro server: the pane host is not open");
	}
	return host;
}

export function enqueue(this s: Server, job: () => Promise<void>): void {
	if (s.stopping) { return; }
	s.jobs.push(job);
	if (!s.working) {
		s.working = true;
		const _running = s.runJobs();
	}
}

async function runJobs(this s: Server): Promise<void> {
	while (s.jobs.length > 0 && !s.stopping) {
		const job = s.jobs.shift()!;
		await job();
	}
	s.jobs = [];
	s.working = false;
}

export function paneIds(this s: Server): PaneId[] {
	const ids: PaneId[] = [];
	for (const tab of s.workspace.tabs) {
		for (const pane of tab.root.panes()) { ids.push(pane.id); }
	}
	return ids;
}

export function rectOf(this s: Server, pane: PaneId): CellRect | null {
	for (const tab of s.workspace.tabs) {
		const session = s.workspace.sessionWith(tab.session);
		const cols = session !== null && session.cols > 0 ? session.cols : s.cols;
		const rows = session !== null && session.rows > 0 ? session.rows : s.rows;
		for (const placed of tab.layout(cols, rows, s.workspace.dividerCells)) {
			if (placed.pane.id == pane) { return placed.rect; }
		}
	}
	return null;
}

export function liveContexts(this s: Server, live: PaneId[]): PaneContext[] {
	const out: PaneContext[] = [];
	for (const context of s.hostOf().contexts()) {
		if (!live.includes(context.pane)) {
			continue;
		}
		const record = s.resumes.find(
			(r: ResumeRecord): boolean => r.pane == context.pane,
		);
		out.push({ ...context, resumes: record?.command[0] ?? "" });
	}
	return out;
}
