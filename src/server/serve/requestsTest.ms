import { ensureDir, exists, removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { ServerLink } from "../../client/link";
import { vtBuild } from "../../vt/vt";
import { PaneContext } from "../../workspace/paneContext";
import { Axis, PaneId } from "../../workspace/tree";
import { CommandKind, Direction, EventKind } from "../../workspace/workspace";
import { askFocus } from "../control";
import { HolderLink, open as openLink } from "../holderLink";
import {
	HOLDER_VERSION,
	HolderDecoder,
	KIND_HELLO,
	KIND_SPAWN,
	PreviousMode,
	create as holderDecoder,
	encodeSpawned,
	encodeWelcome,
	push,
} from "../holderProtocol";
import { Message, MessageKind } from "../protocol";
import { CloseReason, Connection, connectToUnix, listenUnix } from "../transport";
import {
	FIRST,
	Logged,
	Peer,
	attached,
	cleanUp,
	cliHello,
	dial,
	ending,
	kinds,
	latestContext,
	opened,
	printed,
	say,
	seqsRise,
	serving,
	setupAt,
	socketIn,
	stopped,
	typed,
	until,
} from "./rig";
import { Server, enqueue } from "./server";
import { start } from "./start";

when (!windows) {
	function answers(p: Peer): string[] {
		const out: string[] = [];
		for (const m of p.got) {
			if (m.kind == MessageKind.Busy) {
				out.push(`${m.pane as int32} ${m.busy}`);
			}
		}
		return out;
	}

	class Heard { rtts: float64[] = []; }

	test "input reaches the shell and its output arrives in rising seq" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		typed(a, "printf 'round%strip\\n' -\r");
		assert await until((): boolean =>
			printed(a, FIRST).includes("round-trip"),
		), printed(a, FIRST);
		typed(a, "printf 'second%sline\\n' -\r");
		assert await until((): boolean =>
			printed(a, FIRST).includes("second-line"),
		);
		assert seqsRise(a, FIRST);
		await stopped(s, ended);
		cleanUp(socket);
	}

	function focusedTo(p: Peer, pane: PaneId): boolean {
		let last: PaneId | null = null;
		for (const m of p.got) {
			if (
				m.kind == MessageKind.Event && m.event.kind == EventKind.FocusChanged
			) {
				last = m.event.pane;
			}
		}
		return last !== null && last == pane;
	}

	test "a shell knows its pane id, and a focus asked from that pane moves every attached client's focus" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		typed(a, "printf 'pane=%s;\\n' \"$HARO_PANE_ID\"\r");
		assert await until((): boolean =>
			printed(a, FIRST).includes("pane=1;"),
		), printed(a, FIRST);
		say(a, {
			kind: MessageKind.Command,
			command: {
				kind: CommandKind.Split,
				pane: FIRST,
				axis: Axis.SideBySide,
				before: false,
			},
		});
		const second = 2 as PaneId;
		assert await until(
			(): boolean => opened(a, second) && focusedTo(a, second),
		), kinds(a);
		const moved = await askFocus(socket, second, Direction.Left);
		assert moved.ok, moved.ok ? "" : moved.error;
		assert await until((): boolean => focusedTo(a, FIRST)), kinds(a);
		const edge = await askFocus(socket, FIRST, Direction.Left);
		assert edge.ok;
		const back = await askFocus(socket, FIRST, Direction.Right);
		assert back.ok;
		assert await until((): boolean => focusedTo(a, second)), kinds(a);
		assert !logged.text.includes("refused"), logged.text;
		await stopped(s, ended);
		cleanUp(socket);
	}

	class Gate { open: boolean = false; }

	test "input reaches the shell while the server's job queue is held" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		const marker = `${socket.slice(0, socket.lastIndexOf("/"))}/typed`;
		const gate = new Gate();
		s.enqueue(async (): Promise<void> => {
			while (!gate.open) { await sleepAsync(2); }
		});
		typed(a, `printf x > ${marker}\r`);
		const reached = await until((): boolean => exists(marker));
		gate.open = true;
		assert reached, logged.text;
		await stopped(s, ended);
		cleanUp(socket);
	}

	test "a client asking whether a pane is busy gets the pane's answer, and an unknown pane is not busy" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		typed(a, "printf 'idle%sshell\\n' -\r");
		assert await until((): boolean => printed(a, FIRST).includes("idle-shell"));
		say(a, { kind: MessageKind.AskBusy, pane: FIRST });
		say(a, { kind: MessageKind.AskBusy, pane: 9 as PaneId });
		assert await until((): boolean => answers(a).length == 2), kinds(a);
		assert answers(a).join(",") == "1 false,9 false", answers(a).join(",");
		await stopped(s, ended);
		cleanUp(socket);
	}

	function contextText(c: PaneContext | null): string {
		return c === null
			? "no context"
			: `cwd=${c.cwd} root=${c.root} branch=${c.branch} upstream=${c.upstream} ahead=${c.ahead} behind=${c.behind} error=${c.error}`;
	}

	// Runs what it is asked to and answers nothing after, as a holder another
	// process suspended.
	function startsThenFallsSilent(c: Connection): void {
		const frames = HolderDecoder.holderDecoder();
		c.start((chunk: uint8[]): void => {
			const got = frames.push(chunk);
			if (!got.ok) { return; }
			for (const f of got.value) {
				if (f.kind == KIND_HELLO) {
					const _welcomed = c.send(encodeWelcome({
						version: HOLDER_VERSION, instance: "silent", pid: 1, build: "silent",
						draining: false, previous: PreviousMode.None, panes: [], login: null,
					}));
				} else if (f.kind == KIND_SPAWN) {
					const _ran = c.send(encodeSpawned(f.pane, { pid: 9 }));
				}
			}
		}, (why: CloseReason): void => {});
	}

	test "a window attaches while the holder of a pane does not answer" {
		const socket = socketIn();
		const holderSocket = socketIn();
		const logged = new Logged();
		const holders: Connection[] = [];
		const listening = listenUnix(holderSocket, {
			accepted: (c: Connection): void => {
				holders.push(c);
				startsThenFallsSilent(c);
			},
			failed: (): void => {},
		});
		assert listening.ok;
		const started = await Server.start(
			setupAt(socket, logged),
			async (): Promise<Result<HolderLink, string>> => {
				const conn = await connectToUnix(holderSocket, 2000);
				if (!conn.ok) { return Result.err("no connection"); }
				const link = await HolderLink.openLink(conn.value, setupAt(socket, logged).log, holderSocket);
				if (link.ok) { link.value.answerMs = 50; }
				return link;
			},
		);
		assert started.ok;
		const s = started.value;
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		say(a, { kind: MessageKind.AskBusy, pane: FIRST });
		const b = await attached(socket, vtBuild());
		assert answers(a).join(",") == "1 false", answers(a).join(",");
		assert logged.text.includes("did not answer within 50 ms"), logged.text;
		b.conn.close();
		listening.value.close();
		for (const h of holders) { h.close(); }
		await stopped(s, ended);
		cleanUp(socket);
		cleanUp(holderSocket);
	}

	test "a window's sync of a pane's branch pushes its commits, shows the sync while it runs and the counts after" {
		const socket = socketIn();
		const logged = new Logged();
		const base = join(tmpDir(), `haro-serve-sync-${Date.now()}`);
		assert ensureDir(base).ok;
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		try {
			const a = await attached(socket, vtBuild());
			const who = "-c user.name=Haro -c user.email=haro@example.invalid";
			typed(
				a,
				`cd ${base} && git init -q --bare -b main remote.git && git clone -q remote.git mine && cd mine && ` +
					`git ${who} commit -q --allow-empty -m first && git push -q -u origin HEAD:main && ` +
					`git ${who} commit -q --allow-empty -m second && printf '\\033]7;file://%s%s\\007' "$(hostname)" "$PWD" && ` +
					`printf 'ready%sone\\n' -\r`,
			);
			assert await until((): boolean =>
				printed(a, FIRST).includes("ready-one"),
			), logged.text;
			assert await until(
				(): boolean => (latestContext(a)?.ahead ?? 0) == 1,
			), contextText(latestContext(a));
			assert latestContext(a)?.upstream == "origin/main";
			say(a, { kind: MessageKind.Sync, pane: FIRST });
			assert await until((): boolean => {
				const c = latestContext(a);
				return c !== null && !c.syncing && c.ahead == 0 && c.behind == 0;
			}), `${latestContext(a)?.error ?? "no context"} ${logged.text}`;
			assert (latestContext(a)?.error ?? "x") == "", latestContext(a)?.error ??
				"";
		} finally {
			await stopped(s, ended);
			cleanUp(socket);
			assert removeAll(base).ok;
		}
	}

	test "stop asked through the protocol ends the server with 0, its shells and its socket" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		const asker = await dial(socket);
		say(asker, cliHello());
		say(asker, { kind: MessageKind.Stop });
		assert await until((): boolean => ended.code >= 0), logged.text;
		assert ended.code == 0;
		assert await until((): boolean => asker.closed && a.closed);
		assert logged.text.includes("stop asked by local"), logged.text;
		const again = await connectToUnix(socket, 500);
		assert !again.ok;
		cleanUp(socket);
	}

	test "stop before Hello is refused and the server keeps serving" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const rude = await dial(socket);
		say(rude, { kind: MessageKind.Stop });
		assert await until((): boolean => rude.closed);
		assert ended.code < 0;
		const a = await attached(socket, vtBuild());
		assert a.got[0].kind == MessageKind.Welcome;
		await stopped(s, ended);
		cleanUp(socket);
	}

	test "a client's ping is answered with a pong of its nonce, and a link turns pongs into a smoothed round trip" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const p = await dial(socket);
		say(p, cliHello());
		say(p, { kind: MessageKind.Ping, nonce: 41, rttMicros: 42000 });
		assert await until((): boolean =>
			p.got.some(
				(m: Message): boolean => m.kind == MessageKind.Pong && m.nonce == 41,
			),
		), kinds(p);
		const conn = await connectToUnix(socket, 2000);
		assert conn.ok;
		if (conn.ok) {
			const link = new ServerLink(conn.value);
			link.begin();
			link.send(cliHello());
			const heard = new Heard();
			link.measure((ms: float64): void => { heard.rtts.push(ms); });
			assert await until((): boolean => heard.rtts.length > 0), logged.text;
			assert link.rttMs !== null && heard.rtts[0] >= 0;
			link.detach();
		}
		await stopped(s, ended);
		cleanUp(socket);
	}
}
