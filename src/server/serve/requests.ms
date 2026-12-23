import { pid } from "std/process";
import { PaneId, panes } from "../../workspace/tree";
import { CommandKind, WorkspaceCommand } from "../../workspace/workspace";
import { recordedCommand } from "../agentRecord";
import { HARO_BUILD, HARO_RELEASE } from "../buildVersion";
import { busy, foreground, looked, write } from "../paneHost";
import {
	Message,
	MessageKind,
	create as decoder,
	greet,
	push,
	screenFormat,
} from "../protocol";
import { follow, received as traceReceived, wrote } from "../trace";
import { Client } from "./client";
import { run } from "./commands";
import { screenTo, sendTo, tellUnseen, unseenChanged } from "./delivery";
import { broadcastLayouts, sendLayout } from "./layouts";
import { Server, enqueue, hostOf, log, paneIds } from "./server";
import { recordResume } from "./resumes";
import { restartAfterPause, stop } from "./shutdown";

export function data(this s: Server, c: Client, chunk: uint8[]): void {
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
	match (m.kind) {
		MessageKind.Attach => {
			s.enqueue(async (): Promise<void> => { await s.attach(c); });
		},
		MessageKind.Command => s.command(c, m.command),
		MessageKind.Input => {
			if (c.remote) { s.stampTyped(m.pane); }
			s.input(m.pane, m.bytes);
		},
		MessageKind.Fit => s.fit(c, m.cols, m.rows),
		MessageKind.AskBusy => s.answerBusy(c, m.pane),
		MessageKind.Bye => c.conn.finish(),
		MessageKind.AskStatus => s.answerStatus(c),
		MessageKind.Stop => {
			s.log(`stop asked by ${c.identity}`);
			s.stop(0);
		},
		MessageKind.Restart => {
			s.log(`restart asked by ${c.identity}: the programs are handed ` +
				"over to the next server");
			const _restarting = s.restartAfterPause();
		},
		MessageKind.Paused => { c.pausing = false; },
		MessageKind.Ping => {
			c.rttMs = (m.rttMicros as float64) / 1000;
			s.sendTo(c, { kind: MessageKind.Pong, nonce: m.nonce });
		},
		MessageKind.Looked => {
			if (s.hostOf().looked(m.pane, m.turns)) { s.broadcastLayouts(); }
		},
		MessageKind.Resume => s.answerResume(c, m.pane, m.command),
		MessageKind.Agent => s.answerResume(
			c,
			m.pane,
			recordedCommand(m.agent, m.session, m.args) ?? [],
		),
		MessageKind.AskForeground => s.answerForeground(c, m.pane),
		MessageKind.Sync => { const _synced = s.syncPane(m.pane); },
		_ => s.refuse(c, `${m.kind.toString()} is a message only the server sends`),
	}
}

function command(this s: Server, c: Client, asked: WorkspaceCommand): void {
	s.enqueue(async (): Promise<void> => { await s.run(asked, c); });
}

function answerBusy(this s: Server, c: Client, pane: PaneId): void {
	s.enqueue(async (): Promise<void> => {
		const busy = await s.hostOf().busy(pane);
		s.sendTo(c, { kind: MessageKind.Busy, pane: pane, busy: busy });
	});
}

function answerForeground(this s: Server, c: Client, pane: PaneId): void {
	s.enqueue(async (): Promise<void> => {
		const words = await s.hostOf().foreground(pane);
		s.sendTo(c, { kind: MessageKind.Foreground, pane: pane, words: words });
	});
}

function answerResume(
	this s: Server,
	c: Client,
	pane: PaneId,
	command: string[],
): void {
	const refusal = s.recordResume(pane, command);
	if (refusal != "") {
		s.sendTo(c, { kind: MessageKind.Refused, reason: refusal });
	}
}

function answerStatus(this s: Server, c: Client): void {
	const attached = s.clients.filter((o: Client): boolean => o.attached);
	s.sendTo(c, {
		kind: MessageKind.Status,
		listeners: [...s.serving],
		clients: attached.map((o: Client): string => o.identity),
	});
}

function refuse(this s: Server, c: Client, reason: string): void {
	s.log(`client refused: ${reason}`);
	s.sendTo(c, { kind: MessageKind.Refused, reason: reason });
	c.conn.finish();
}

function hello(this s: Server, c: Client, m: Message): void {
	if (m.kind != MessageKind.Hello) { return; }
	const answer = greet(
		m.version, pid, s.vtBuild, HARO_BUILD, HARO_RELEASE, s.setup.login,
	);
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

function typeInto(
	this s: Server,
	pane: PaneId,
	bytes: Vec<uint8>,
	row: int32,
): boolean {
	const written = s.hostOf().write(pane, bytes);
	s.trace?.wrote(row, performance.now());
	return written;
}

async function syncPane(this s: Server, pane: PaneId): Promise<void> {
	const failed = await s.hostOf().sync(pane);
	if (failed != "") {
		s.log(`sync of pane ${pane as int32} failed: ${failed}`);
	}
	s.broadcastLayouts();
}
