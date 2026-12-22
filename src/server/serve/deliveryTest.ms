import { exists } from "std/fs";
import {
	connectUnix,
	createUnixSocket,
	recvAsync,
	send as sendRaw,
} from "std/net";
import { append } from "../../pty/bytes";
import { vtBuild } from "../../vt/vt";
import { Axis, PaneId } from "../../workspace/tree";
import { CommandKind } from "../../workspace/workspace";
import { Message, MessageKind, ScreenFormat, encode, push } from "../protocol";
import { Connection } from "../transport";
import {
	FIRST,
	Logged,
	Peer,
	attached,
	cleanUp,
	dial,
	ending,
	formatOf,
	hello,
	kinds,
	opened,
	printed,
	say,
	screenFor,
	screensOf,
	seqsRise,
	serving,
	setupAt,
	socketIn,
	stopped,
	typed,
	until,
	watched,
} from "./rig";

when (!windows) {
	function lastScreenAt(p: Peer, pane: PaneId): int32 {
		let at: int32 = -1;
		for (let i: int32 = 0; i < p.got.length; i++) {
			const m = p.got[i];
			if (m.kind == MessageKind.Screen && m.pane == pane) { at = i; }
		}
		return at;
	}

	function rawSay(fd: int32, m: Message): void {
		const bytes = encode(m);
		if (!bytes.ok || sendRaw(fd, bytes.value) != bytes.value.length) {
			throw new Error(`${m.kind} not sent`);
		}
	}

	test "a client that falls behind skips to a fresh screen of the pane, then output after it, and stays connected" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		s.jumpBytes = 256 * 1024;
		const ended = ending(s);
		const slow = createUnixSocket();
		assert connectUnix(slow, socket) == 0;
		rawSay(slow, hello(vtBuild()));
		rawSay(slow, { kind: MessageKind.Attach });
		assert await until(
			(): boolean => s.clients.length == 1 && s.clients[0].attached,
		), logged.text;
		const flooded = `${socket.slice(0, socket.lastIndexOf("/"))}/flooded`;
		const flood = 20 * 1024 * 1024;
		rawSay(slow, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [
				...`head -c ${flood} /dev/zero | tr '\\0' x; touch ${flooded}\r`.asBytes(),
			],
		});
		assert await until((): boolean => exists(flooded)), logged.text;
		const p = watched(new Peer(new Connection(slow)));
		assert await until(
			(): boolean => screensOf(p, FIRST) >= 2,
		), `${kinds(p)} ${logged.text}`;
		say(p, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [...`printf 'after%sjump\\n' -\r`.asBytes()],
		});
		assert await until((): boolean =>
			printed(p, FIRST).includes("after-jump"),
		), `${kinds(p)} ${logged.text}`;
		assert !p.closed && p.broken == "", p.broken;
		assert !logged.text.includes("fell too far behind"), logged.text;
		const last = lastScreenAt(p, FIRST);
		let before: uint64 = 0;
		let after: uint64 = 0;
		let received: int64 = 0;
		for (let i: int32 = 0; i < p.got.length; i++) {
			const m = p.got[i];
			if (m.kind == MessageKind.Output && m.pane == FIRST) {
				received += m.bytes.length as int64;
				if (i < last) {
					before = m.seq;
				} else if (after == 0) {
					after = m.seq;
				}
			}
		}
		assert after > before, `${before} then ${after}`;
		assert seqsRise(p, FIRST);
		assert received * 2 <
			(flood as int64), `${received} bytes of a ${flood} byte flood`;
		await stopped(s, ended);
		cleanUp(socket);
	}

	async function readSlowly(p: Peer, pauseMs: number): Promise<void> {
		while (true) {
			const chunk = await recvAsync(p.conn.fd, 64 * 1024);
			if (chunk.length == 0) {
				p.closed = true;
				return;
			}
			const bytes: uint8[] = [];
			bytes.append(chunk);
			const got = p.decoder.push(bytes);
			if (!got.ok) {
				p.broken = got.error.toString();
				return;
			}
			for (const m of got.value) { p.got.push(m); }
			await sleepAsync(pauseMs);
		}
	}

	function outputBytes(
		p: Peer,
		pane: PaneId,
		from: int32,
		until: int32,
	): int64 {
		let total: int64 = 0;
		for (let i = from; i < until; i++) {
			const m = p.got[i];
			if (m.kind == MessageKind.Output && m.pane == pane) {
				total += m.bytes.length as int64;
			}
		}
		return total;
	}

	function printedAt(
		p: Peer,
		pane: PaneId,
		from: int32,
		wanted: string,
	): int32 {
		let text = "";
		for (let i = from; i < p.got.length; i++) {
			const m = p.got[i];
			if (m.kind == MessageKind.Output && m.pane == pane) {
				text += m.bytes.asString();
				if (text.includes(wanted)) { return i; }
			}
		}
		return -1;
	}

	test "a flooding pane neither jumps a client that keeps reading nor queues far ahead of another pane's echo" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const fd = createUnixSocket();
		assert connectUnix(fd, socket) == 0;
		const p = new Peer(new Connection(fd));
		const _reading = readSlowly(p, 2);
		say(p, hello(vtBuild()));
		say(p, { kind: MessageKind.Attach });
		assert await until((): boolean => screenFor(p, FIRST) !== null), kinds(p);
		say(p, {
			kind: MessageKind.Command,
			command: {
				kind: CommandKind.Split,
				pane: FIRST,
				axis: Axis.SideBySide,
				before: false,
			},
		});
		const second = 2 as PaneId;
		assert await until((): boolean => opened(p, second)), logged.text;
		say(p, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [...`yes flooding\r`.asBytes()],
		});
		assert await until(
			(): boolean => outputBytes(p, FIRST, 0, p.got.length) > 4 * 1024 * 1024,
		), logged.text;
		const from = p.got.length;
		say(p, {
			kind: MessageKind.Input,
			pane: second,
			bytes: [...`printf 'quick%secho\\n' -\r`.asBytes()],
		});
		assert await until(
			(): boolean => printedAt(p, second, from, "quick-echo") >= 0,
		), logged.text;
		const ahead = outputBytes(
			p,
			FIRST,
			from,
			printedAt(p, second, from, "quick-echo"),
		);
		assert ahead <
			1024 *
				1024, `${ahead} flood bytes arrived between the echo's input and the echo`;
		assert screensOf(p, FIRST) ==
			1, `${screensOf(p, FIRST)} screens: ${logged.text}`;
		assert !p.closed && p.broken == "", p.broken;
		say(p, { kind: MessageKind.Input, pane: FIRST, bytes: [0x03] });
		await stopped(s, ended);
		cleanUp(socket);
	}

	test "a screen over the limit is sent empty as VT bytes and logged" {
		const socket = socketIn();
		const logged = new Logged();
		const setup = setupAt(socket, logged);
		const s = await serving({ ...setup, screenLimit: 1 });
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		const shot = screenFor(a, FIRST);
		assert formatOf(shot) == ScreenFormat.VtBytes;
		if (shot !== null && shot.kind == MessageKind.Screen) {
			assert shot.bytes.length == 0;
		}
		assert logged.text.includes(
			"pane 1 screen sent empty: SnapshotTooLarge",
		), logged.text;
		await stopped(s, ended);
		cleanUp(socket);
	}

	function arrivalOf(p: Peer, text: string): float64 {
		return p.heardAt.findIndex((t: string): boolean => t.includes(text)) < 0
			? -1
			: p.heardTimes[p.heardAt.findIndex((t: string): boolean =>
					t.includes(text),
				)];
	}

	test "a remote client's unsolicited output waits out the pacing window, its keystroke echo and a local client's output do not" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		s.paceCapMs = 600;
		const ended = ending(s);
		const near = await attached(socket, vtBuild());
		const far = await dial(socket);
		say(far, { kind: MessageKind.Proxied });
		say(far, hello(vtBuild()));
		say(far, { kind: MessageKind.Attach });
		say(far, { kind: MessageKind.Ping, nonce: 1, rttMicros: 2000000 });
		assert await until(
			(): boolean =>
				screenFor(far, FIRST) !== null &&
				far.got.some((m: Message): boolean => m.kind == MessageKind.Pong),
		);
		typed(near, "stty -echo; echo R''EADY\r");
		assert await until((): boolean =>
			printed(far, FIRST).includes("READY"),
		), logged.text;
		await sleepAsync(800);
		typed(near, "sleep 0.3; echo L''ATE\r");
		assert await until((): boolean =>
			printed(far, FIRST).includes("LATE"),
		), logged.text;
		const late = arrivalOf(far, "LATE") - arrivalOf(near, "LATE");
		assert late >= 400, `${late}`;
		await sleepAsync(800);
		say(far, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [...("stty echo; echo K''EY\r").asBytes()],
		});
		assert await until((): boolean =>
			printed(far, FIRST).includes("KEY"),
		), logged.text;
		const key = arrivalOf(far, "KEY") - arrivalOf(near, "KEY");
		assert key < 300, `${key}`;
		await stopped(s, ended);
		cleanUp(socket);
	}

	function lastUnseen(p: Peer): string {
		let said = "none";
		for (const m of p.got) {
			if (m.kind == MessageKind.Unseen && m.pane == FIRST) {
				said = m.unseen ? "unseen" : "seen";
			}
		}
		return said;
	}

	test "a remote client is told when a pane reads a line without echo and when it echoes again, a local one is not" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const near = await attached(socket, vtBuild());
		const far = await dial(socket);
		say(far, { kind: MessageKind.Proxied });
		say(far, hello(vtBuild()));
		say(far, { kind: MessageKind.Attach });
		assert await until((): boolean => screenFor(far, FIRST) !== null);
		say(far, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [
				...("stty -echo; echo A''SK; read secret; stty echo; echo D''ONE\r").asBytes(),
			],
		});
		assert await until(
			(): boolean => lastUnseen(far) == "unseen",
		), `${kinds(far)} ${logged.text}`;
		say(far, {
			kind: MessageKind.Input,
			pane: FIRST,
			bytes: [...("hidden\r").asBytes()],
		});
		assert await until(
			(): boolean =>
				printed(far, FIRST).includes("DONE") && lastUnseen(far) == "seen",
		), kinds(far);
		assert lastUnseen(near) == "none";
		await stopped(s, ended);
		cleanUp(socket);
	}
}
