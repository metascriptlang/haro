import { removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { PaneContext } from "../../workspace/paneContext";
import { PaneId } from "../../workspace/tree";
import { EventKind } from "../../workspace/workspace";
import {
	Decoder,
	MAX_SCREEN_BYTES,
	Message,
	MessageKind,
	PROTOCOL_VERSION,
	Role,
	ScreenFormat,
	create,
	encode,
	push,
} from "../protocol";
import {
	HOLDER_VERSION,
	HeldPane,
	HolderDecoder,
	KIND_HELLO,
	KIND_SPAWN,
	PreviousMode,
	create as holderDecoder,
	encodeSpawned,
	encodeTail,
	encodeWelcome,
	push as pushHolder,
} from "../holderProtocol";
import { CloseReason, Connection, connectToUnix } from "../transport";
import { Server, ServerSetup } from "./server";
import { stop } from "./shutdown";
import { start } from "./start";

when (!windows) {
	export const COLS: int32 = 80;
	export const ROWS: int32 = 24;
	const WAIT_MS: number = 10000;
	export const FIRST: PaneId = 1 as PaneId;

	export class Logged { text: string = ""; }

	export class Peer {
		readonly conn: Connection;
		decoder: Decoder = Decoder.create();
		got: Message[] = [];
		heardAt: string[] = [];
		heardTimes: float64[] = [];
		closed: boolean = false;
		broken: string = "";
		version: uint32 = PROTOCOL_VERSION;

		constructor(conn: Connection) { this.conn = conn; }
	}

	let made: int32 = 0;

	export function socketIn(): string {
		made += 1;
		return join(join(tmpDir(), `haro-serve-${Date.now()}-${made}`), "s.sock");
	}

	export function cleanUp(socket: string): void {
		const _removed = removeAll(socket.slice(0, socket.lastIndexOf("/")));
	}

	export function setupAt(socket: string, logged: Logged): ServerSetup {
		return {
			launch: {
				command: "sh",
				shellScripts: null,
				startIn: null,
				originCwd: false,
			},
			socket: socket,
			dividerCells: { cols: 1, rows: 1 },
			tailnet: null,
			screenLimit: MAX_SCREEN_BYTES,
			log: (line: string): void => { logged.text += `${line}\n`; },
			kept: "",
			resumeAgents: false,
			resumeAfterMs: 0,
			restartAfterMs: 50,
			login: 0,
		};
	}

	export async function until(done: () => boolean): Promise<boolean> {
		const deadline = Date.now() + WAIT_MS;
		while (!done()) {
			if (Date.now() > deadline) { return false; }
			await sleepAsync(2);
		}
		return true;
	}

	export async function serving(setup: ServerSetup): Promise<Server> {
		const started = await Server.start(setup);
		if (!started.ok) { throw new Error(`no server: ${started.error}`); }
		return started.value;
	}

	export function watched(p: Peer): Peer {
		p.conn.start((chunk: uint8[]): void => {
			const got = p.decoder.push(chunk);
			if (!got.ok) {
				p.broken = got.error.toString();
				return;
			}
			for (const m of got.value) {
				p.got.push(m);
				if (m.kind == MessageKind.Output) {
					p.heardAt.push(printed(p, m.pane));
					p.heardTimes.push(performance.now());
				}
			}
		}, (why: CloseReason): void => { p.closed = true; });
		return p;
	}

	export async function dial(socket: string): Promise<Peer> {
		const got = await connectToUnix(socket, 2000);
		if (!got.ok) { throw new Error(`no connection to ${socket}`); }
		return watched(new Peer(got.value));
	}

	export function say(p: Peer, m: Message): void {
		const bytes = encode(m, p.version);
		if (!bytes.ok) { throw new Error(`encode refused: ${bytes.error}`); }
		if (!p.conn.send(bytes.value)) { throw new Error(`${m.kind} not sent`); }
	}

	export function hello(
		build: string,
		version: uint32 = PROTOCOL_VERSION,
	): Message {
		return {
			kind: MessageKind.Hello,
			version: version,
			role: Role.Window,
			cols: COLS,
			rows: ROWS,
			vtBuild: build,
		};
	}

	export function cliHello(): Message {
		return {
			kind: MessageKind.Hello,
			version: PROTOCOL_VERSION,
			role: Role.Cli,
			cols: 0,
			rows: 0,
			vtBuild: "",
		};
	}

	export function typed(p: Peer, text: string): void {
		say(p, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [...text.asBytes()],
		});
	}

	export async function attached(
		socket: string,
		build: string,
		version: uint32 = PROTOCOL_VERSION,
	): Promise<Peer> {
		const p = await dial(socket);
		p.version = version;
		say(p, hello(build, version));
		say(p, { kind: MessageKind.Attach });
		if (!(await until((): boolean => screenFor(p, FIRST) !== null))) {
			throw new Error(`no screen: ${kinds(p)}`);
		}
		return p;
	}

	export function kinds(p: Peer): string {
		return p.got.map((m: Message): string => m.kind.toString()).join(",");
	}

	export function screenFor(p: Peer, pane: PaneId): Message | null {
		let found: Message | null = null;
		for (const m of p.got) {
			if (m.kind == MessageKind.Screen && m.pane == pane) { found = m; }
		}
		return found;
	}

	export function printed(p: Peer, pane: PaneId): string {
		let text = "";
		for (const m of p.got) {
			if (m.kind == MessageKind.Output && m.pane == pane) {
				text += m.bytes.asString();
			}
		}
		return text;
	}

	export function screensOf(p: Peer, pane: PaneId): int32 {
		return p.got.filter(
			(m: Message): boolean => m.kind == MessageKind.Screen && m.pane == pane,
		).length as int32;
	}

	export function seqsRise(p: Peer, pane: PaneId): boolean {
		let last: uint64 = 0;
		let seen = 0;
		for (const m of p.got) {
			if (m.kind == MessageKind.Output && m.pane == pane) {
				if (m.seq <= last) { return false; }
				last = m.seq;
				seen += 1;
			}
		}
		return seen > 0;
	}

	export function opened(p: Peer, pane: PaneId): boolean {
		for (const m of p.got) {
			if (
				m.kind == MessageKind.Event &&
				m.event.kind == EventKind.PaneOpened &&
				m.event.pane == pane
			) {
				return true;
			}
		}
		return false;
	}

	export function formatOf(m: Message | null): ScreenFormat | null {
		if (m === null || m.kind != MessageKind.Screen) { return null; }
		return m.format;
	}

	export class Ended { code: int32 = -1; }

	// A holder that runs `panes`, each having printed "first words", starts what
	// it is asked to and answers nothing else, as one another process suspended.
	export function answersOnlyStarts(c: Connection, panes: HeldPane[]): void {
		const frames = HolderDecoder.holderDecoder();
		c.start((chunk: uint8[]): void => {
			const got = frames.pushHolder(chunk);
			if (!got.ok) { return; }
			for (const f of got.value) {
				if (f.kind == KIND_HELLO) {
					const _welcomed = c.send(encodeWelcome({
						version: HOLDER_VERSION, instance: "silent", pid: 1, build: "silent",
						draining: false, previous: PreviousMode.None, panes: panes, login: null,
					}));
					for (const p of panes) {
						const _tail = c.send(encodeTail(p.id, [..."first words\r\n".asBytes()]));
					}
				} else if (f.kind == KIND_SPAWN) {
					const _ran = c.send(encodeSpawned(f.pane, { pid: 9 }));
				}
			}
		}, (why: CloseReason): void => {});
	}

	export function ending(s: Server): Ended {
		const ended = new Ended();
		s.finished.then((code: int32): void => { ended.code = code; });
		return ended;
	}

	export async function stopped(s: Server, ended: Ended): Promise<void> {
		s.stop(0);
		if (!(await until((): boolean => ended.code >= 0))) {
			throw new Error("the server did not stop");
		}
	}

	export function latestContext(p: Peer): PaneContext | null {
		for (let i: int32 = p.got.length as int32 - 1; i >= 0; i--) {
			const m = p.got[i];
			if (m.kind == MessageKind.Layout) {
				return m.contexts.find((c: PaneContext): boolean => c.pane == FIRST);
			}
		}
		return null;
	}
}
