@compile("./wake.c");

import { Config, PaneCwd } from "../config/config";
import { ptySetWake } from "../pty/nativePty.h";
import { append } from "../pty/bytes";
import { vtBuild } from "../vt/vt";
import { CellRect, DividerCells, Pane, PaneId, panes } from "../workspace/tree";
import {
	CommandKind,
	EventKind,
	Workspace,
	WorkspaceCommand,
	WorkspaceEvent,
	activeSession,
	apply,
	create,
	focusedPane,
	layout,
	restored,
	sessionWith,
} from "../workspace/workspace";
import { AgentRecord, agentArgv, flagsOf, recordRefusal, resumeCommand, runsShell } from "./agents";
import { forgetKeptWorkspace, readKeptWorkspace, setAside, writeKeptWorkspace } from "./workspaceFile";
import { SessionSelection, applySelected, followPane, selectedSession, selectedTab } from "../workspace/session/selection";
import { PaneContext } from "../workspace/paneContext";
import {
	HostLaunch,
	PaneHost,
	apply as applyEvent,
	busy,
	closeAll,
	contexts,
	holding,
	looked,
	open,
	readsUnseen,
	release,
	reopen,
	snapshot,
	wake as wakePanes,
	write,
	HolderStart,
	endHeld,
	adopt,
	dropUnclaimed,
	handover,
} from "./paneHost";
import {
	Decoder,
	MAX_SCREEN_BYTES,
	Message,
	MessageKind,
	PROTOCOL_VERSION,
	ScreenFormat,
	create as decoder,
	encode,
	encodeOutput,
	greet,
	packed,
	pausesInput,
	push,
	screenFormat,
} from "./protocol";
import {
	PeerInfo,
	TailnetAllow,
	TailnetError,
	TailnetSelf,
	identityOf,
	listenAddress,
	peerAllowed,
	tailnetSelf,
} from "./tailnet";
import {
	CloseReason,
	Connection,
	ListenError,
	Listener,
	listenTcp,
	listenUnix,
	peerAddress,
	socketPath,
} from "./transport";
import { Trace, follow, handed, jumped, received as traceReceived, save, sentUpTo, tracing, wrote } from "./trace";
import { serverWake, serverWakeClose, serverWakeOpen } from "./wake.h";
import { TermError } from "../controller/term";
import { HolderLink } from "./holderLink";
import { releaseCoreLock } from "./core";
import { stamped } from "./logTime";

when (windows) {
	@include("windows.h");

	extern function GetCurrentProcessId(): uint32;

	function processId(): int32 { return GetCurrentProcessId() as int32; }
} else {
	@include("unistd.h");

	extern function getpid(): int32;

	function processId(): int32 { return getpid(); }
}

const DEFAULT_COLS: int32 = 80;
const DEFAULT_ROWS: int32 = 24;
const WAKE_READ_BYTES: int32 = 64;
const JUMP_BYTES: int64 = 8 * 1024 * 1024;
const FLOW_BYTES: int64 = 256 * 1024;
const STALL_MS: float64 = 250;
const FLUSH_ON_EXIT_MS: int32 = 2000;
export const PAUSE_MS: float64 = 2000;
const KEEP_AFTER_MS: int32 = 500;
const RESUME_AFTER_MS: int32 = 4000;
const RESTART_AFTER_MS: int32 = 1500;
const STEADY_MS: float64 = 10000;
const RESTART_STEPS: int32[] = [1, 2, 4, 8, 20, 40];
const MAX_ADMITTING: int32 = 8;
const LOCAL: string = "local";
const PACED_RTT_MS: float64 = 20;
const PACE_MS: float64 = 8;
const ECHO_MS: float64 = 50;
const PACED_BYTES: int32 = 64 * 1024;

export struct ServeOptions {
	config: Config;
	shellScripts: string | null;
	startIn: string | null;
	dividerCells: DividerCells;
	kept: string;
}

export struct TailnetListen {
	address: string;
	port: int32;
	admits: string;
	admit: (remote: string) => Promise<Result<PeerInfo, TailnetError>>;
}

export struct TailnetChoice {
	port: int32;
	allow: TailnetAllow;
}

export function tailnetListen(self: TailnetSelf, port: int32, allow: TailnetAllow): TailnetListen {
	return {
		address: listenAddress(self),
		port: port,
		admits: allow == TailnetAllow.Owner ? `its owner ${self.loginName}` : "any identified tailnet user",
		admit: (remote: string): Promise<Result<PeerInfo, TailnetError>> => peerAllowed(remote, self, allow),
	};
}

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
}

enum Sight {
	Skipped,
	Shooting,
	Live,
}

struct HeldFrame {
	seq: int64;
	frame: uint8[];
}

struct PacedOutput {
	pane: PaneId;
	seq: int64;
	bytes: Vec<uint8>;
	readAt: float64;
}

struct Typed {
	pane: PaneId;
	at: float64;
}

class PaneView {
	readonly pane: PaneId;
	sight: Sight = Sight.Skipped;
	after: int64 = 0;
	held: Vec<HeldFrame> = [];

	constructor(pane: PaneId) { this.pane = pane; }
}

class Client {
	readonly selection: SessionSelection = { session: null };
	readonly conn: Connection;
	readonly identity: string;
	decoder: Decoder = Decoder.create();
	greeted: boolean = false;
	version: uint32 = PROTOCOL_VERSION;
	attached: boolean = false;
	vtBuild: string = "";
	cols: int32 = 0;
	rows: int32 = 0;
	views: PaneView[] = [];
	resyncQueued: boolean = false;
	rttMs: float64 = 0;
	remote: boolean = false;
	paced: Vec<PacedOutput> = [];
	pacing: number | null = null;
	pausing: boolean = false;

	constructor(conn: Connection, identity: string) {
		this.conn = conn;
		this.identity = identity;
	}
}

function viewOf(this c: Client, pane: PaneId): PaneView | null {
	for (const v of c.views) {
		if (v.pane == pane) { return v; }
	}
	return null;
}

function viewFor(this c: Client, pane: PaneId): PaneView {
	const found = c.viewOf(pane);
	if (found !== null) { return found; }
	const made = new PaneView(pane);
	c.views.push(made);
	return made;
}

function live(this c: Client, pane: PaneId): boolean {
	const v = c.viewOf(pane);
	return v === null ? c.attached : v.sight == Sight.Live;
}

function skipping(this c: Client): boolean {
	return c.views.some((v: PaneView): boolean => v.sight == Sight.Skipped);
}

struct PaneExit {
	pane: PaneId;
	code: int32;
}

struct LostPane {
	pane: PaneId;
	step: int32;
	startedAt: float64;
}

export function lostByExit(code: int32): boolean { return code > 128 && code <= 192; }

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
	agents: AgentRecord[] = [];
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
		this.finished = new Promise<int32>((resolve: (code: int32) => void): void => {
			this.resolve = resolve;
		});
	}
}

function log(this s: Server, line: string): void {
	s.setup.log(`haro server: ${line}`);
}

function hostOf(this s: Server): PaneHost {
	const host = s.host;
	if (host === null) { throw new Error("haro server: the pane host is not open"); }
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

function sendTo(this s: Server, c: Client, m: Message): void {
	const bytes = encode(m, c.version);
	if (!bytes.ok) {
		s.log(`${m.kind.toString()} not sent: ${bytes.error.toString()}`);
		return;
	}
	s.flushPaced(c);
	const _sent = c.conn.send(s.packedFor(c, bytes.value));
}

function packedFor(this s: Server, c: Client, frame: uint8[]): uint8[] {
	return c.remote && s.packing ? packed(frame) : frame;
}

function sendLayout(this s: Server, c: Client): void {
	const live = s.paneIds();
	s.sendTo(c, {
		kind: MessageKind.Layout,
		sessions: s.workspace.sessions,
		contexts: s.liveContexts(live),
		tabs: s.workspace.tabs,
		active: c.selection.selectedTab(s.workspace)?.id ?? null,
	});
}

function liveContexts(this s: Server, live: PaneId[]): PaneContext[] {
	const out: PaneContext[] = [];
	for (const context of s.hostOf().contexts()) {
		if (!live.includes(context.pane)) { continue; }
		const record = s.agents.find((r: AgentRecord): boolean => r.pane == context.pane);
		out.push({ ...context, resumes: record?.agent ?? "" });
	}
	return out;
}

function broadcastLayouts(this s: Server): void {
	for (const c of s.clients) {
		if (c.attached) { s.sendLayout(c); }
	}
	s.keepSoon();
}

function recordAgent(this s: Server, pane: PaneId, agent: string, session: string, args: string): string {
	if (!s.paneIds().includes(pane)) {
		s.log(`agent record for pane ${pane as int32} dropped: no such pane`);
		return `pane ${pane as int32} does not exist`;
	}
	s.agents = s.agents.filter((r: AgentRecord): boolean => !(r.pane == pane));
	if (agent != "") {
		let flags = args;
		if (flags == "") {
			const context = s.hostOf().contexts().find((c: PaneContext): boolean => c.pane == pane);
			const argv = agentArgv(agent, context?.foreground ?? []);
			const kept = argv === null ? "" : flagsOf(agent, argv);
			if (kept === null) {
				s.log(`agent record for pane ${pane as int32} skipped: a one-shot ${agent} run`);
				s.keepSoon();
				return "";
			}
			flags = kept;
		}
		const refusal = recordRefusal(agent, session, flags);
		if (refusal != "") {
			s.log(`agent record for pane ${pane as int32} refused: ${refusal}`);
			return refusal;
		}
		s.agents.push({ pane: pane, agent: agent, session: session, args: flags });
	}
	s.keepSoon();
	return "";
}

function keepSoon(this s: Server): void {
	if (s.setup.kept == "" || s.stopping || s.emptied || s.keeping !== null) { return; }
	s.keeping = setTimeout((): void => {
		s.keeping = null;
		s.keepNow();
	}, KEEP_AFTER_MS);
}

function keepNow(this s: Server): void {
	if (s.setup.kept == "" || s.emptied || s.workspace.tabs.length == 0) { return; }
	const live = s.paneIds();
	const wrote = writeKeptWorkspace(s.setup.kept, {
		sessions: s.workspace.sessions, tabs: s.workspace.tabs, active: s.workspace.active,
		contexts: s.liveContexts(live),
		agents: s.agents.filter((r: AgentRecord): boolean => live.includes(r.pane)),
	});
	if (!wrote.ok) { s.log(`the workspace was not kept: ${wrote.error}`); }
}

async function reopenKept(this s: Server): Promise<void> {
	const path = s.setup.kept;
	const read = readKeptWorkspace(path);
	if (!read.ok) {
		const aside = setAside(path);
		s.log(`the kept workspace was not reopened: ${read.error}${aside == "" ? "" : `; it was moved to ${aside}`}`);
		return;
	}
	const kept = read.value;
	if (kept === null) { return; }
	const restored = Workspace.restored(s.setup.dividerCells, kept.sessions, kept.tabs, kept.active);
	if (!restored.ok) {
		const aside = setAside(path);
		s.log(`the kept workspace was not reopened: ${restored.error.toString()}${aside == "" ? "" : `; it was moved to ${aside}`}`);
		return;
	}
	s.workspace = restored.value;
	const failed: PaneId[] = [];
	for (const id of s.paneIds()) {
		const context = kept.contexts.find((c: PaneContext): boolean => c.pane == id);
		const refused = await s.reopenPane(id, context?.cwd ?? "", context);
		if (refused !== null) {
			s.log(`pane ${id as int32} did not reopen: ${refused.toString()}`);
			failed.push(id);
		}
	}
	s.hostOf().focused = s.workspace.focusedPane();
	s.log(`reopened the kept workspace: ${s.workspace.tabs.length} tab(s), ${s.paneIds().length} pane(s)`);
	for (const pane of failed) { await s.run({ kind: CommandKind.ClosePane, pane: pane }); }
	const live = s.paneIds();
	s.agents = kept.agents.filter((r: AgentRecord): boolean => live.includes(r.pane));
	s.resumeSoon(s.agents);
}

function resumeAgents(this s: Server, waiting: AgentRecord[]): void {
	if (s.stopping) { return; }
	const contexts = s.hostOf().contexts();
	let resumed: int32 = 0;
	for (const r of waiting) {
		if (!s.agents.some((x: AgentRecord): boolean => x.pane == r.pane && x.session == r.session)) { continue; }
		const context = contexts.find((c: PaneContext): boolean => c.pane == r.pane);
		const foreground = context?.foreground ?? [];
		if (!runsShell(foreground)) {
			s.log(`pane ${r.pane as int32} not resumed: ${foreground.length == 0 ? "no foreground program seen" : `${foreground[0]} runs`}`);
			continue;
		}
		const command = resumeCommand(r);
		if (command === null) { continue; }
		if (s.hostOf().write(r.pane, [...`${command}\r`.asBytes()])) {
			resumed += 1;
			s.log(`pane ${r.pane as int32} resumed: ${command}`);
		}
	}
	if (resumed > 0) { s.broadcastLayouts(); }
}

function broadcastEvent(this s: Server, event: WorkspaceEvent): void {
	for (const c of s.clients) {
		if (!c.attached) { continue; }
		if (event.kind == EventKind.FocusChanged) {
			const focused = c.selection.selectedTab(s.workspace)?.focused ?? null;
			if (focused === null || !(focused == event.pane)) { continue; }
		}
		if (event.kind == EventKind.TabsChanged) {
			const active = c.selection.selectedTab(s.workspace)?.id ?? null;
			s.sendTo(c, { kind: MessageKind.Event, event: {
				kind: EventKind.TabsChanged, tabs: event.tabs, active: active,
			} });
		} else {
			s.sendTo(c, { kind: MessageKind.Event, event: event });
		}
	}
}

function broadcast(this s: Server, m: Message): void {
	for (const c of s.clients) {
		if (c.attached) { s.sendTo(c, m); }
	}
}

function output(this s: Server, pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64): void {
	const frame = encodeOutput(pane, seq as uint64, bytes);
	if (!frame.ok) {
		s.log(`Output not sent: ${frame.error.toString()}`);
		return;
	}
	let remote = false;
	for (const c of s.clients) {
		if (c.remote && c.live(pane) && s.paces(c, pane, performance.now())) {
			s.pace(c, pane, seq, bytes, readAt);
		} else {
			if (c.remote) { s.flushPaced(c, pane); }
			s.route(c, pane, seq, frame.value, readAt, bytes.length);
		}
		remote = remote || c.remote && c.attached;
	}
	if (remote && s.unseenChanged(pane)) { s.tellUnseen(pane); }
}

function unseenChanged(this s: Server, pane: PaneId): boolean {
	const now = s.hostOf().readsUnseen(pane);
	if (now == s.unseen.includes(pane)) { return false; }
	s.unseen = now ? [...s.unseen, pane] : s.unseen.filter((p: PaneId): boolean => !(p == pane));
	return true;
}

function tellUnseen(this s: Server, pane: PaneId): void {
	const told: Message = { kind: MessageKind.Unseen, pane: pane, unseen: s.unseen.includes(pane) };
	for (const c of s.clients) {
		if (c.remote && c.attached) { s.sendTo(c, told); }
	}
}

function route(
	this s: Server,
	c: Client,
	pane: PaneId,
	seq: int64,
	frame: uint8[],
	readAt: float64,
	carried: int32,
): void {
	const view = c.viewOf(pane);
	if (view === null) {
		if (c.attached) { s.forward(c, pane, seq, frame, readAt, carried); }
	} else if (view.sight == Sight.Shooting) {
		view.held.push({ seq: seq, frame: frame });
	} else if (view.sight == Sight.Live && seq > view.after) {
		s.forward(c, pane, seq, frame, readAt, carried);
	}
}

function paces(this s: Server, c: Client, pane: PaneId, now: float64): boolean {
	if (c.rttMs < PACED_RTT_MS) { return false; }
	for (const t of s.typed) {
		if (t.pane == pane) { return now - t.at > ECHO_MS; }
	}
	return true;
}

function pace(this s: Server, c: Client, pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64): void {
	let at = -1;
	for (let i = 0; i < c.paced.length; i++) {
		if (c.paced[i].pane == pane) { at = i; }
	}
	if (at < 0) {
		c.paced.push({ pane: pane, seq: seq, bytes: [], readAt: readAt });
		at = c.paced.length - 1;
	}
	c.paced[at].seq = seq;
	c.paced[at].bytes.append(bytes);
	if (c.paced[at].bytes.length >= PACED_BYTES) {
		s.flushPaced(c, pane);
		return;
	}
	if (c.pacing === null) {
		c.pacing = setTimeout((): void => {
			c.pacing = null;
			s.flushPaced(c);
		}, Math.max(1, Math.round(Math.min(s.paceCapMs, c.rttMs / 2))) as int32);
	}
}

function flushPaced(this s: Server, c: Client, only: PaneId | null = null): void {
	if (c.paced.length == 0) { return; }
	const all = c.paced;
	c.paced = [];
	for (const p of all) {
		if (only !== null && !(p.pane == only)) {
			c.paced.push(p);
			continue;
		}
		const frame = encodeOutput(p.pane, p.seq as uint64, p.bytes);
		if (!frame.ok) {
			s.log(`Output not sent: ${frame.error.toString()}`);
			continue;
		}
		s.route(c, p.pane, p.seq, frame.value, p.readAt, p.bytes.length);
	}
	if (c.paced.length == 0 && c.pacing !== null) {
		clearTimeout(c.pacing);
		c.pacing = null;
	}
}

function forward(
	this s: Server,
	c: Client,
	pane: PaneId,
	seq: int64,
	frame: uint8[],
	readAt: float64,
	carried: int32,
): void {
	if (c.conn.queued() + (frame.length as int64) > s.jumpBytes) {
		s.jump(c, pane);
		return;
	}
	const _sent = c.conn.send(s.packedFor(c, frame), pane as int32);
	s.trace?.handed(c.conn, pane, seq, readAt, carried);
}

function jump(this s: Server, c: Client, pane: PaneId): void {
	s.trace?.jumped(pane, c.conn.queued());
	const _dropped = c.conn.drop(pane as int32);
	c.viewFor(pane).sight = Sight.Skipped;
	for (const other of s.paneIds()) {
		if (other != pane && c.conn.drop(other as int32) > 0) { c.viewFor(other).sight = Sight.Skipped; }
	}
	s.resyncWhenIdle(c);
}

function resyncWhenIdle(this s: Server, c: Client): void {
	if (c.resyncQueued) { return; }
	c.resyncQueued = true;
	c.conn.whenIdle((): void => {
		s.enqueue(async (): Promise<void> => { await s.resync(c); });
	});
}

async function resync(this s: Server, c: Client): Promise<void> {
	const wanted = screenFormat(c.vtBuild, s.vtBuild);
	for (const tab of s.workspace.tabs) {
		for (const pane of tab.root.panes()) {
			if (!c.conn.isOpen()) { return; }
			const view = c.viewOf(pane.id);
			if (view !== null && view.sight == Sight.Skipped) { await s.screenTo(c, pane, wanted); }
		}
	}
	c.resyncQueued = false;
	if (c.skipping()) { s.resyncWhenIdle(c); }
}

function paneIds(this s: Server): PaneId[] {
	const ids: PaneId[] = [];
	for (const tab of s.workspace.tabs) {
		for (const pane of tab.root.panes()) { ids.push(pane.id); }
	}
	return ids;
}

function kick(this s: Server): void {
	if (s.stopping) { return; }
	s.hostOf().wakePanes();
}

function room(this s: Server, pane: PaneId): boolean {
	const now = performance.now();
	let backed = false;
	for (const c of s.clients) {
		if (!c.live(pane) || c.conn.stalled(now, STALL_MS)) { continue; }
		if (c.conn.queuedFor(pane as int32) < FLOW_BYTES) { return true; }
		backed = true;
	}
	if (backed) { s.recheckAfterStall(); }
	return !backed;
}

function recheckAfterStall(this s: Server): void {
	if (s.recheckQueued) { return; }
	s.recheckQueued = true;
	setTimeout((): void => {
		s.recheckQueued = false;
		s.releaseHeld();
	}, STALL_MS);
}

function releaseHeld(this s: Server): void {
	const host = s.host;
	if (host !== null && !s.stopping && host.holding()) { host.release(); }
}

function sentOn(this s: Server, c: Client, total: int64): void {
	const trace = s.trace;
	if (trace !== null && trace.followed === c.conn) { trace.sentUpTo(total); }
	s.releaseHeld();
}

function exited(this s: Server, pane: PaneId, code: int32): void {
	s.exits.push({ pane: pane, code: code });
	s.enqueue(async (): Promise<void> => { await s.closeExited(); });
}

async function closeExited(this s: Server): Promise<void> {
	const exits = s.exits;
	s.exits = [];
	for (const e of exits) {
		if (lostByExit(e.code) && !s.stopping && s.paneIds().includes(e.pane)) {
			s.keepLost(e.pane, `its shell was killed (exit ${e.code})`);
			continue;
		}
		s.log(`pane ${e.pane as int32} exited with ${e.code}`);
		s.broadcast({ kind: MessageKind.Exited, pane: e.pane, code: e.code });
		await s.run({ kind: CommandKind.ClosePane, pane: e.pane });
	}
}

function keepLost(this s: Server, pane: PaneId, why: string): void {
	const now = Date.now();
	const was = s.lost.find((l: LostPane): boolean => l.pane == pane) ?? null;
	const step = was === null || (was.startedAt > 0 && now - was.startedAt >= STEADY_MS) ? 0 :
		Math.min(was.step + 1, RESTART_STEPS.length - 1) as int32;
	s.lost = s.lost.filter((l: LostPane): boolean => !(l.pane == pane));
	s.lost.push({ pane: pane, step: step, startedAt: 0 });
	const delay = RESTART_STEPS[step] * s.setup.restartAfterMs;
	s.log(`pane ${pane as int32} lost: ${why}; a new shell starts in its folder in ${delay} ms`);
	setTimeout((): void => { s.enqueue(async (): Promise<void> => { await s.restartLost(pane); }); }, delay);
}

function rectOf(this s: Server, pane: PaneId): CellRect | null {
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

async function reopenPane(this s: Server, pane: PaneId, cwd: string, kept: PaneContext | null = null): Promise<TermError | null> {
	const rect = s.rectOf(pane);
	if (rect === null) { throw new Error(`internal: pane ${pane as int32} reopens outside every tab`); }
	const refused = await s.hostOf().reopen(pane, rect, cwd, kept);
	s.screenReplaced(pane);
	return refused;
}

function screenReplaced(this s: Server, pane: PaneId): void {
	for (const c of s.clients) {
		if (!c.attached) { continue; }
		c.viewFor(pane).sight = Sight.Skipped;
		s.resyncWhenIdle(c);
	}
}

function resumeSoon(this s: Server, records: AgentRecord[]): void {
	if (!s.setup.resumeAgents || records.length == 0) { return; }
	const waiting = [...records];
	setTimeout((): void => { s.resumeAgents(waiting); }, s.setup.resumeAfterMs);
}

async function restartLost(this s: Server, pane: PaneId): Promise<void> {
	if (s.stopping || !s.paneIds().includes(pane)) { return; }
	const cwd = s.hostOf().contexts().find((c: PaneContext): boolean => c.pane == pane)?.cwd ?? "";
	const refused = await s.reopenPane(pane, cwd);
	if (refused !== null) {
		s.keepLost(pane, `a new shell did not start: ${refused.toString()}`);
		return;
	}
	for (let i = 0; i < s.lost.length; i++) { if (s.lost[i].pane == pane) { s.lost[i].startedAt = Date.now(); } }
	s.log(`pane ${pane as int32} restarted in ${cwd == "" ? "its start folder" : cwd}`);
	s.resumeSoon(s.agents.filter((r: AgentRecord): boolean => r.pane == pane));
}

async function run(this s: Server, c: WorkspaceCommand, client: Client | null = null): Promise<void> {
	if (s.stopping) { return; }
	client?.selection.followPane(s.workspace, c);
	const selected = client === null ? s.workspace.activeSession() : client.selection.selectedSession(s.workspace);
	const cols = client !== null && client.cols > 0 ? client.cols : (selected?.cols ?? s.cols);
	const rows = client !== null && client.rows > 0 ? client.rows : (selected?.rows ?? s.rows);
	const events = client === null
		? s.workspace.apply(c, cols, rows)
		: client.selection.applySelected(s.workspace, c, cols, rows);
	if (!events.ok) {
		s.log(`${c.kind.toString()} refused: ${events.error.toString()}`);
		return;
	}
	if (events.value.length > 0) { s.broadcastLayouts(); }
	const failed: PaneId[] = [];
	for (const e of events.value) {
		if (e.kind == EventKind.PaneClosed) { s.forget(e.pane); }
		s.broadcastEvent(e);
		const refused = await s.hostOf().applyEvent(e);
		if (refused !== null && e.kind == EventKind.PaneOpened) {
			const reason = `pane ${e.pane as int32} did not start: ${refused.toString()}`;
			s.log(reason);
			s.broadcast({ kind: MessageKind.Failed, pane: e.pane, reason: reason });
			failed.push(e.pane);
		}
		if (e.kind == EventKind.WorkspaceEmpty) {
			s.emptied = true;
			forgetKeptWorkspace(s.setup.kept);
			s.log(`the last pane closed after ${c.kind.toString()}`);
			s.stop(0);
			return;
		}
	}
	for (const pane of failed) { await s.run({ kind: CommandKind.ClosePane, pane: pane }); }
}

function forget(this s: Server, pane: PaneId): void {
	s.agents = s.agents.filter((r: AgentRecord): boolean => !(r.pane == pane));
	s.lost = s.lost.filter((l: LostPane): boolean => !(l.pane == pane));
	s.typed = s.typed.filter((t: Typed): boolean => !(t.pane == pane));
	s.unseen = s.unseen.filter((p: PaneId): boolean => !(p == pane));
	for (const c of s.clients) {
		c.views = c.views.filter((v: PaneView): boolean => v.pane != pane);
	}
}

async function attach(this s: Server, c: Client): Promise<void> {
	if (s.workspace.tabs.length == 0) {
		if (c.cols > 0 && c.rows > 0) {
			s.cols = c.cols;
			s.rows = c.rows;
		}
		await s.run({ kind: CommandKind.NewTab }, c);
	}
	if (!c.conn.isOpen() || s.stopping) { return; }
	s.sendLayout(c);
	const wanted = screenFormat(c.vtBuild, s.vtBuild);
	for (const tab of s.workspace.tabs) {
		for (const pane of tab.root.panes()) { await s.screenTo(c, pane, wanted); }
	}
	c.attached = true;
	if (c.remote) {
		for (const id of s.paneIds()) {
			if (s.unseenChanged(id)) {
				s.tellUnseen(id);
			} else if (s.unseen.includes(id)) {
				s.sendTo(c, { kind: MessageKind.Unseen, pane: id, unseen: true });
			}
		}
	}
	s.trace?.follow(c.conn);
}

async function screenTo(this s: Server, c: Client, pane: Pane, wanted: ScreenFormat): Promise<void> {
	const cols = pane.rect.cols;
	const rows = pane.rect.rows;
	const view = c.viewFor(pane.id);
	s.flushPaced(c, pane.id);
	view.sight = Sight.Shooting;
	view.held = [];
	const shot = await s.hostOf().snapshot(pane.id, wanted, s.setup.screenLimit);
	if (view.sight != Sight.Shooting || !c.conn.isOpen()) { return; }
	view.sight = Sight.Live;
	view.after = shot.ok ? shot.value.seq : 0;
	if (shot.ok) {
		s.sendTo(c, {
			kind: MessageKind.Screen,
			pane: pane.id,
			cols: cols,
			rows: rows,
			format: shot.value.format,
			bytes: shot.value.bytes[0..shot.value.bytes.length].slice(),
		});
	} else {
		s.log(`pane ${pane.id as int32} screen sent empty: ${shot.error.toString()}`);
		s.sendTo(c, {
			kind: MessageKind.Screen,
			pane: pane.id,
			cols: cols,
			rows: rows,
			format: ScreenFormat.VtBytes,
			bytes: [],
		});
	}
	const held = view.held;
	view.held = [];
	for (const h of held) {
		if (h.seq > view.after && view.sight == Sight.Live) { s.forward(c, pane.id, h.seq, h.frame, -1, h.frame.length); }
	}
}

function refuse(this s: Server, c: Client, reason: string): void {
	s.log(`client refused: ${reason}`);
	s.sendTo(c, { kind: MessageKind.Refused, reason: reason });
	c.conn.finish();
}

function hello(this s: Server, c: Client, m: Message): void {
	if (m.kind != MessageKind.Hello) { return; }
	const answer = greet(m.version, processId(), s.vtBuild);
	s.sendTo(c, answer);
	if (answer.kind == MessageKind.Refused) {
		s.log(`client refused: ${answer.reason}`);
		c.conn.finish();
		return;
	}
	c.greeted = true;
	c.version = m.version;
	c.vtBuild = m.vtBuild;
	c.cols = m.cols;
	c.rows = m.rows;
}

function fit(this s: Server, c: Client, cols: int32, rows: int32): void {
	if (cols < 1 || rows < 1) {
		s.log(`fit ${cols}x${rows} ignored: a size needs at least one cell`);
		return;
	}
	s.enqueue(async (): Promise<void> => {
		c.cols = cols;
		c.rows = rows;
		await s.run({ kind: CommandKind.Fit }, c);
	});
}

function received(this s: Server, c: Client, m: Message): void {
	if (m.kind == MessageKind.Proxied) {
		c.remote = true;
		return;
	}
	if (!c.greeted) {
		if (m.kind == MessageKind.Hello) {
			s.hello(c, m);
		} else {
			s.refuse(c, `${m.kind.toString()} before Hello`);
		}
		return;
	}
	if (m.kind == MessageKind.Attach) {
		s.enqueue(async (): Promise<void> => { await s.attach(c); });
	} else if (m.kind == MessageKind.Command) {
		const command = m.command;
		s.enqueue(async (): Promise<void> => { await s.run(command, c); });
	} else if (m.kind == MessageKind.Input) {
		if (c.remote) { s.stampTyped(m.pane); }
		s.input(m.pane, m.bytes);
	} else if (m.kind == MessageKind.Fit) {
		s.fit(c, m.cols, m.rows);
	} else if (m.kind == MessageKind.AskBusy) {
		const pane = m.pane;
		s.enqueue(async (): Promise<void> => {
			const busy = await s.hostOf().busy(pane);
			s.sendTo(c, { kind: MessageKind.Busy, pane: pane, busy: busy });
		});
	} else if (m.kind == MessageKind.Bye) {
		c.conn.finish();
	} else if (m.kind == MessageKind.AskStatus) {
		s.sendTo(c, { kind: MessageKind.Status, listeners: [...s.serving], clients: s.attachedIdentities() });
	} else if (m.kind == MessageKind.Stop) {
		s.log(`stop asked by ${c.identity}`);
		s.stop(0);
	} else if (m.kind == MessageKind.Restart) {
		s.log(`restart asked by ${c.identity}: the programs are handed over to the next server`);
		const _restarting = s.restartAfterPause();
	} else if (m.kind == MessageKind.Paused) {
		c.pausing = false;
	} else if (m.kind == MessageKind.Ping) {
		c.rttMs = (m.rttMicros as float64) / 1000;
		s.sendTo(c, { kind: MessageKind.Pong, nonce: m.nonce });
	} else if (m.kind == MessageKind.Looked) {
		if (s.hostOf().looked(m.pane, m.turns)) { s.broadcastLayouts(); }
	} else if (m.kind == MessageKind.Agent) {
		const refusal = s.recordAgent(m.pane, m.agent, m.session, m.args);
		if (refusal != "") { s.sendTo(c, { kind: MessageKind.Refused, reason: refusal }); }
	} else if (m.kind == MessageKind.Sync) {
		const _synced = s.syncPane(m.pane);
	} else {
		s.refuse(c, `${m.kind.toString()} is a message only the server sends`);
	}
}

async function syncPane(this s: Server, pane: PaneId): Promise<void> {
	const failed = await s.hostOf().sync(pane);
	if (failed != "") { s.log(`sync of pane ${pane as int32} failed: ${failed}`); }
	s.broadcastLayouts();
}

function stampTyped(this s: Server, pane: PaneId): void {
	const now = performance.now();
	for (let i = 0; i < s.typed.length; i++) {
		if (s.typed[i].pane == pane) {
			s.typed[i].at = now;
			return;
		}
	}
	s.typed.push({ pane: pane, at: now });
}

function input(this s: Server, pane: PaneId, bytes: uint8[]): void {
	const host = s.hostOf();
	const owned: Vec<uint8> = [...bytes];
	const row = s.trace?.traceReceived(pane) ?? -1;
	if (s.inputsHeld == 0 && host.paneOf(pane) !== null) {
		const _written = s.typeInto(pane, owned, row);
		return;
	}
	s.inputsHeld += 1;
	s.enqueue(async (): Promise<void> => {
		s.inputsHeld -= 1;
		if (!s.typeInto(pane, owned, row)) {
			s.log(`input for unknown pane ${pane as int32} dropped`);
		}
	});
}

function typeInto(this s: Server, pane: PaneId, bytes: Vec<uint8>, row: int32): boolean {
	const written = s.hostOf().write(pane, bytes);
	s.trace?.wrote(row, performance.now());
	return written;
}

function data(this s: Server, c: Client, chunk: uint8[]): void {
	const got = c.decoder.push(chunk);
	if (!got.ok) {
		s.refuse(c, `malformed stream: ${got.error.toString()}`);
		return;
	}
	for (const m of got.value) {
		if (!c.conn.isOpen()) { return; }
		s.received(c, m);
	}
}

function attachedIdentities(this s: Server): string[] {
	const out: string[] = [];
	for (const c of s.clients) {
		if (c.attached) { out.push(c.identity); }
	}
	return out;
}

// Not a queued job: a job stuck on a holder must not keep the restart, its remedy, from running. A stop that arrives
// during the pause wins, and ends the programs as a stop does.
async function restartAfterPause(this s: Server): Promise<void> {
	if (s.pausing || s.stopping) { return; }
	s.pausing = true;
	await s.pauseInput();
	s.restarting = true;
	s.stop(0);
}

// Each window that can pause answers behind every keystroke it sent before, and those keystrokes reach
// their programs before the holders are told to hand over; what it types next waits in the window for the
// next server. A window that does not answer within PAUSE_MS is not waited for.
async function pauseInput(this s: Server): Promise<void> {
	const pausing = s.clients.filter((c: Client): boolean => c.attached && pausesInput(c.version) && c.conn.isOpen());
	for (const c of pausing) {
		c.pausing = true;
		s.sendTo(c, { kind: MessageKind.Pause });
	}
	const deadline = performance.now() + PAUSE_MS;
	const waiting = (): boolean => pausing.some((c: Client): boolean => c.pausing && c.conn.isOpen());
	while (waiting() && performance.now() < deadline) { await sleepAsync(5); }
	if (waiting()) { s.log(`a window did not answer the pause within ${PAUSE_MS} ms; what it typed since may be lost`); }
}

function welcome(this s: Server, conn: Connection, identity: string): void {
	if (s.stopping) {
		conn.close();
		return;
	}
	const c = new Client(conn, identity);
	c.remote = identity != LOCAL;
	s.clients.push(c);
	conn.watchSent((total: int64): void => { s.sentOn(c, total); });
	conn.start((chunk: uint8[]): void => { s.data(c, chunk); }, (why: CloseReason): void => {
		c.paced = [];
		const pacing = c.pacing;
		if (pacing !== null) { clearTimeout(pacing); }
		c.pacing = null;
		s.clients = s.clients.filter((other: Client): boolean => other !== c);
		if (why == CloseReason.Backlogged) { s.log("a client fell too far behind and was cut"); }
		s.releaseHeld();
	});
}

function admit(this s: Server, conn: Connection, tailnet: TailnetListen): void {
	const remote = peerAddress(conn.fd);
	if (remote === null) {
		s.log("tailnet peer refused: its address is unknown");
		conn.close();
		return;
	}
	if (s.admitting.length >= MAX_ADMITTING) {
		s.log(`tailnet peer ${remote} refused: ${MAX_ADMITTING} other peers are still being identified`);
		conn.close();
		return;
	}
	s.admitting.push(conn);
	const _checking = s.identify(conn, remote, tailnet);
}

async function identify(this s: Server, conn: Connection, remote: string, tailnet: TailnetListen): Promise<void> {
	const allowed = await tailnet.admit(remote);
	s.admitting = s.admitting.filter((other: Connection): boolean => other !== conn);
	if (s.stopping || !conn.isOpen()) {
		conn.close();
		return;
	}
	if (!allowed.ok) {
		s.log(`tailnet peer ${remote} refused: ${allowed.error.detail}`);
		conn.close();
		return;
	}
	const identity = identityOf(allowed.value);
	s.log(`tailnet peer ${remote} (${identity}) admitted`);
	s.welcome(conn, identity);
}

export function stop(this s: Server, code: int32): void {
	if (s.stopping) { return; }
	s.stopping = true;
	const _stopped = s.shutdown(code);
}

async function shutdown(this s: Server, code: int32): Promise<void> {
	for (const l of s.listeners) { l.close(); }
	s.listeners = [];
	for (const c of s.admitting) { c.close(); }
	s.admitting = [];
	serverWakeClose();
	s.wake?.close();
	const keeping = s.keeping;
	if (keeping !== null) {
		clearTimeout(keeping);
		s.keeping = null;
		s.keepNow();
	}
	const host = s.host;
	if (host !== null) {
		if (s.restarting) {
			await host.handover();
		} else {
			await host.endHeld();
		}
		await host.closeAll();
	}
	when (!windows) { releaseCoreLock(); }
	for (const c of s.clients) { c.conn.finish(); }
	const deadline = Date.now() + FLUSH_ON_EXIT_MS;
	while (s.clients.length > 0 && Date.now() < deadline) { await sleepAsync(5); }
	for (const c of s.clients) { c.conn.close(); }
	s.trace?.save();
	s.resolve(code);
}

function openWake(this s: Server): boolean {
	const fd = serverWakeOpen();
	if (fd < 0) {
		s.log("the pty wake did not open");
		return false;
	}
	const wake = new Connection(fd, WAKE_READ_BYTES);
	s.wake = wake;
	wake.start((chunk: uint8[]): void => { s.kick(); }, (why: CloseReason): void => {
		if (!s.stopping) { s.log(`the pty wake closed: ${why.toString()}`); }
	});
	ptySetWake(serverWake);
	return true;
}

function listenTailnet(this s: Server, tailnet: TailnetListen): void {
	const address = tailnet.address;
	const listening = listenTcp(address, tailnet.port, {
		accepted: (c: Connection): void => { s.admit(c, tailnet); },
		failed: (): void => { s.log("the tailnet listener stopped accepting"); },
	});
	if (!listening.ok) {
		s.log(`tailnet ${address}:${tailnet.port} not served: ${listening.error.toString()}`);
		return;
	}
	s.listeners.push(listening.value);
	const serving = `tailnet ${address}:${tailnet.port} for ${tailnet.admits}`;
	s.serving.push(serving);
	s.log(`serving the ${serving}`);
}

export function listenRefusal(path: string, e: ListenError): string {
	return match (e) {
		ListenError.AlreadyRunning => `a server already answers at ${path}`,
		ListenError.UnsafeDir => `${path} is not in a directory only this user owns`,
		ListenError.BindFailed => `${path} could not be bound`,
		ListenError.ListenFailed => `${path} could not be listened on`,
	};
}

// With a holder every program runs there and this server owns no PTY, so the programs outlive it.
export async function start(
	this typeof Server,
	setup: ServerSetup,
	holder: HolderStart | null = null,
	adopted: HolderLink[] = [],
): Promise<Result<Server, string>> {
	const workspace = Workspace.create(setup.dividerCells);
	if (!workspace.ok) { return Result.err(`no workspace: ${workspace.error.toString()}`); }
	const s = new Server(setup, workspace.value);
	const listening = listenUnix(setup.socket, {
		accepted: (c: Connection): void => { s.welcome(c, LOCAL); },
		failed: (): void => { s.log("the socket stopped accepting"); },
	});
	if (!listening.ok) { return Result.err(listenRefusal(setup.socket, listening.error)); }
	s.listeners.push(listening.value);
	s.serving.push(`unix ${setup.socket}`);
	s.host = PaneHost.open(setup.launch, {
		output: (pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64): void => {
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
	s.hostOf().adopt(adopted);
	if (holder === null && !s.openWake()) {
		s.stop(1);
		await s.finished;
		return Result.err("the pty wake did not open");
	}
	await s.reopenKept();
	const dropped = s.hostOf().dropUnclaimed();
	if (dropped > 0) { s.log(`${dropped} held program(s) no pane of the kept workspace claimed were ended`); }
	const tailnet = setup.tailnet;
	if (tailnet !== null) { s.listenTailnet(tailnet); }
	s.log(`serving ${setup.socket}`);
	return Result.ok(s);
}

function logLine(line: string): void {
	console.error(stamped(line));
}

function tailnetOf(choice: TailnetChoice | null, say: (line: string) => void): TailnetListen | null {
	if (choice === null) { return null; }
	const self = tailnetSelf();
	if (!self.ok) {
		say(`haro server: tailnet off, unix socket only: ${self.error.detail}`);
		return null;
	}
	return tailnetListen(self.value, choice.port, choice.allow);
}

export function configuredTailnet(config: Config): TailnetChoice | null {
	if (!config.serverTailnet) { return null; }
	return { port: config.serverTailnetPort, allow: TailnetAllow.Owner };
}

export async function serveOn(
	options: ServeOptions,
	tailnet: TailnetChoice | null,
	log: (line: string) => void,
	holder: HolderStart | null = null,
	adopted: HolderLink[] = [],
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
	}, holder, adopted);
	if (!started.ok) {
		log(`haro server: ${started.error}`);
		return 1;
	}
	return await started.value.finished;
}

export async function serve(options: ServeOptions): Promise<int32> {
	return await serveOn(options, configuredTailnet(options.config), logLine);
}
