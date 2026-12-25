import {
	chmod,
	ensureDir,
	exists,
	mkdir,
	remove,
	removeAll,
	writeFile,
} from "std/fs";
import { env } from "std/process";
import { vtBuild } from "../../vt/vt";
import { PaneContext } from "../../workspace/paneContext";
import { Axis, Pane, PaneId, panes } from "../../workspace/tree";
import { CommandKind, Tab } from "../../workspace/workspace";
import { askResume } from "../control";
import {
	HolderLink,
	answersWithin,
	greet,
	open as openLink,
} from "../holderLink";
import { ResumeRecord } from "../resume";
import { MessageKind } from "../protocol";
import { Connection, connectToUnix, listenUnix } from "../transport";
import { readKeptHolders } from "../workspaceFile";
import { lostByExit } from "./lostPanes";
import { Server } from "./server";
import { start } from "./start";
import {
	FIRST,
	Logged,
	Peer,
	answersOnlyStarts,
	attached,
	cleanUp,
	ending,
	latestContext,
	opened,
	printed,
	say,
	screensOf,
	serving,
	setupAt,
	socketIn,
	stopped,
	typed,
	until,
} from "./rig";

when (!windows) {
	function lastCwd(p: Peer, pane: PaneId): string {
		for (let i = p.got.length - 1; i >= 0; i--) {
			const m = p.got[i];
			if (m.kind != MessageKind.Layout) {
				continue;
			}
			const context = m.contexts.find(
				(c: PaneContext): boolean => c.pane == pane,
			);
			return context?.cwd ?? "";
		}
		return "";
	}

	function lastPanes(p: Peer): string {
		for (let i = p.got.length - 1; i >= 0; i--) {
			const m = p.got[i];
			if (m.kind != MessageKind.Layout) {
				continue;
			}
			return m.tabs
				.map((t: Tab): string =>
					t.root
						.panes()
						.map((x: Pane): string => `${x.id as int32}`)
						.join("+"),
				)
				.join(",");
		}
		return "";
	}

	test "a stopped server keeps its workspace and the next one reopens each pane in its folder" {
		const socket = socketIn();
		const logged = new Logged();
		const dir = socket.slice(0, socket.lastIndexOf("/"));
		const kept = `${dir}/workspace.bin`;
		const folder = `${dir}-work/kept-folder`;
		assert ensureDir(folder).ok;
		const s = await serving({ ...setupAt(socket, logged), kept: kept });
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		typed(
			a,
			`cd '${folder}' && printf '\\033]7;file://%s%s\\007' "$(hostname)" "$PWD"\r`,
		);
		say(a, {
			kind: MessageKind.Command,
			command: {
				kind: CommandKind.Split,
				pane: FIRST,
				axis: Axis.SideBySide,
				before: false,
			},
		});
		assert await until(
			(): boolean =>
				opened(a, 2 as PaneId) && lastCwd(a, FIRST).endsWith("/kept-folder"),
		), `${lastCwd(a, FIRST)} ${logged.text}`;
		await stopped(s, ended);
		assert exists(kept), logged.text;
		const again = await serving({ ...setupAt(socket, logged), kept: kept });
		const endedAgain = ending(again);
		const b = await attached(socket, vtBuild());
		assert lastPanes(b) == "1+2", `${lastPanes(b)} ${logged.text}`;
		typed(b, "printf 'at:%s:\\n' \"$PWD\"\r");
		assert await until((): boolean =>
			printed(b, FIRST).includes("/kept-folder:"),
		), `${printed(b, FIRST)} ${logged.text}`;
		assert logged.text.includes(
			"reopened the kept workspace: 1 tab(s), 2 pane(s)",
		), logged.text;
		await stopped(again, endedAgain);
		cleanUp(socket);
		const _work = removeAll(`${dir}-work`);
	}

	test "a reopened pane with a recorded agent gets its resume command typed once its shell is up" {
		const socket = socketIn();
		const logged = new Logged();
		const dir = socket.slice(0, socket.lastIndexOf("/"));
		const kept = `${dir}/workspace.bin`;
		const resuming = {
			...setupAt(socket, logged),
			kept: kept,
			resumeAgents: true,
			resumeAfterMs: 300,
		};
		const s = await serving(resuming);
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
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
		assert await until((): boolean => opened(a, second)), logged.text;
		const recorded = await askResume(
			socket,
			second,
			["claude", "--model", "opus", "--resume", "s1"],
		);
		assert recorded.ok;
		assert s.resumes.some(
			(r: ResumeRecord): boolean => r.pane == second && r.command.includes("s1"),
		), "askResume returned before the server held the record";
		const refused = await askResume(socket, FIRST, ["claude", "bad\nid"]);
		assert !refused.ok &&
			refused.error.includes("did not record the resume command"), refused.ok
			? "recorded"
			: refused.error;
		assert logged.text.includes("resume command for pane 1 refused"), logged.text;
		const missing = await askResume(socket, 999 as PaneId, ["claude"]);
		assert !missing.ok &&
			missing.error.includes("pane 999 does not exist"), missing.ok
			? "recorded"
			: missing.error;
		await stopped(s, ended);
		const again = await serving(resuming);
		const endedAgain = ending(again);
		const b = await attached(socket, vtBuild());
		assert await until((): boolean =>
			logged.text.includes("pane 2 resumed: claude --model opus --resume s1"),
		), logged.text;
		assert await until((): boolean =>
			printed(b, second).includes("claude --model opus --resume s1"),
		), printed(b, second);
		assert !logged.text.includes("pane 1 resumed"), logged.text;
		await stopped(again, endedAgain);
		cleanUp(socket);
	}

	test "a kept pane comes back with its folder and branch, and its agent resumes, while git has not answered" {
		const socket = socketIn();
		const logged = new Logged();
		const dir = socket.slice(0, socket.lastIndexOf("/"));
		const work = `${dir}-work`;
		const folder = `${work}/repo`;
		const branch = `${work}/branch`;
		assert ensureDir(folder).ok && ensureDir(`${work}/bin`).ok;
		assert writeFile(`${work}/bin/git`, [
			"#!/bin/sh",
			`while [ ! -s '${branch}' ]; do sleep 0.02; done`,
			'case "$*" in',
			`*symbolic-ref*) cat '${branch}' ;;`,
			`*--git-common-dir) echo '${folder}/.git' ;;`,
			`*--show-toplevel) echo '${folder}' ;;`,
			"esac",
			"",
		].join("\n")).ok;
		assert chmod(`${work}/bin/git`, 493).ok;
		assert writeFile(branch, "main\n").ok;
		const path = env.get("PATH");
		const _stubbed = env.set("PATH", `${work}/bin:${path}`);
		const resuming = {
			...setupAt(socket, logged),
			kept: `${dir}/workspace.bin`,
			resumeAgents: true,
			resumeAfterMs: 300,
		};
		try {
			const s = await serving(resuming);
			const ended = ending(s);
			const a = await attached(socket, vtBuild());
			typed(
				a,
				`cd '${folder}' && printf '\\033]7;file://%s%s\\007' "$(hostname)" "$PWD"\r`,
			);
			assert await until((): boolean =>
				lastCwd(a, FIRST).endsWith("/repo") &&
					latestContext(a)?.branch == "main",
			), `${lastCwd(a, FIRST)} ${latestContext(a)?.error} ${logged.text}`;
			assert (await askResume(socket, FIRST, ["claude", "--resume", "s1"])).ok;
			await stopped(s, ended);

			assert remove(branch).ok;
			const again = await serving(resuming);
			const endedAgain = ending(again);
			const b = await attached(socket, vtBuild());
			const back = latestContext(b);
			assert back !== null && back.error == "", back?.error ?? "no context";
			assert back.branch == "main" && back.cwd.endsWith("/repo"),
				`${back.branch} ${back.cwd}`;
			assert await until((): boolean =>
				logged.text.includes("pane 1 resumed: claude --resume s1"),
			), logged.text;
			assert writeFile(branch, "moved\n").ok;
			assert await until(
				(): boolean => latestContext(b)?.branch == "moved",
			), `${latestContext(b)?.branch} ${latestContext(b)?.error}`;
			await stopped(again, endedAgain);
		} finally {
			const _restored = env.set("PATH", path);
			cleanUp(socket);
			const _work = removeAll(work);
		}
	}

	test "a server that starts beside a holder that does not answer shows its pane waiting, starts no shell for it, and shows the program once it answers" {
		const socket = socketIn();
		const nextSocket = socketIn();
		const holderSocket = socketIn();
		const logged = new Logged();
		const state = `${socket.slice(0, socket.lastIndexOf("/"))}-state`;
		const kept = `${state}/workspace.bin`;
		const holders: Connection[] = [];
		const listening = listenUnix(holderSocket, {
			accepted: (c: Connection): void => { holders.push(c); },
			failed: (): void => {},
		});
		assert listening.ok;
		const first = await Server.start(
			{ ...setupAt(socket, logged), kept: kept },
			async (): Promise<Result<HolderLink, string>> => {
				const conn = await connectToUnix(holderSocket, 2000);
				if (!conn.ok || !(await until((): boolean => holders.length == 1))) {
					return Result.err("no connection");
				}
				answersOnlyStarts(holders[0], []);
				return await HolderLink.openLink(conn.value, setupAt(socket, logged).log, holderSocket);
			},
		);
		assert first.ok;
		const a = await attached(socket, vtBuild());
		assert await until((): boolean => {
			const written = readKeptHolders(kept);
			return exists(kept) && written.ok && written.value.length == 1 &&
				written.value[0].holder == holderSocket;
		}), logged.text;

		const conn = await connectToUnix(holderSocket, 2000);
		assert conn.ok;
		const silent = HolderLink.greet(conn.value, setupAt(nextSocket, logged).log, holderSocket);
		assert !(await silent.answersWithin(30));
		let started: int32 = 0;
		const next = await Server.start(
			{ ...setupAt(nextSocket, logged), kept: kept },
			async (): Promise<Result<HolderLink, string>> => {
				started += 1;
				return Result.err("no new holder in this test");
			},
			{ links: [], silent: [silent], gone: [] },
		);
		assert next.ok;
		const b = await attached(nextSocket, vtBuild());
		assert lastPanes(b) == "1" && started == 0, `${lastPanes(b)} ${started}`;
		const before = screensOf(b, FIRST);
		answersOnlyStarts(holders[1], [{ id: 1 as uint32, pid: 9, cols: 80, rows: 24, exit: null }]);
		assert await until((): boolean => screensOf(b, FIRST) > before), logged.text;
		assert started == 0 && !logged.text.includes("lost:"), logged.text;

		for (const s of [first.value, next.value]) {
			const ended = ending(s);
			for (const h of holders) { h.close(); }
			await stopped(s, ended);
		}
		a.conn.close();
		b.conn.close();
		listening.value.close();
		for (const dir of [socket, nextSocket, holderSocket]) { cleanUp(dir); }
		const _state = removeAll(state);
	}

	test "the last pane closing forgets the kept workspace" {
		const socket = socketIn();
		const logged = new Logged();
		const dir = socket.slice(0, socket.lastIndexOf("/"));
		const kept = `${dir}/workspace.bin`;
		const s = await serving({ ...setupAt(socket, logged), kept: kept });
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		assert await until((): boolean => exists(kept)), logged.text;
		typed(a, "exit 0\r");
		assert await until((): boolean => ended.code >= 0), logged.text;
		assert !exists(kept), logged.text;
		cleanUp(socket);
	}

	test "a pane whose shell is killed keeps its place, restarts in its folder, resumes its agent and keeps the workspace" {
		assert lostByExit(137) &&
			lostByExit(129) &&
			!lostByExit(0) &&
			!lostByExit(1) &&
			!lostByExit(128) &&
			!lostByExit(255);
		const socket = socketIn();
		const logged = new Logged();
		const dir = socket.slice(0, socket.lastIndexOf("/"));
		const kept = `${dir}/workspace.bin`;
		const folder = `${dir}-work/lost-folder`;
		assert ensureDir(folder).ok;
		const bin = `${dir}-work/bin`;
		assert ensureDir(bin).ok;
		assert writeFile(`${bin}/claude`, '#!/bin/sh\necho "stub claude $*"\n').ok;
		assert chmod(`${bin}/claude`, 493).ok;
		const setup = setupAt(socket, logged);
		const s = await serving({
			...setup,
			launch: { ...setup.launch, command: `PATH='${bin}':"$PATH" exec sh` },
			kept: kept,
			resumeAgents: true,
			resumeAfterMs: 300,
		});
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		typed(
			a,
			`cd '${folder}' && printf '\\033]7;file://%s%s\\007' "$(hostname)" "$PWD"\r`,
		);
		assert await until((): boolean =>
			lastCwd(a, FIRST).endsWith("/lost-folder"),
		), `${lastCwd(a, FIRST)} ${logged.text}`;
		const recorded = await askResume(
			socket,
			FIRST,
			["claude", "--resume", "s1"],
		);
		assert recorded.ok;
		const shots = screensOf(a, FIRST);
		typed(a, "kill -9 $$\r");
		assert await until((): boolean =>
			logged.text.includes("pane 1 resumed: claude --resume s1"),
		), logged.text;
		assert logged.text.includes(
			"pane 1 lost: its shell was killed (exit 137)",
		), logged.text;
		assert logged.text.includes("pane 1 restarted in ") &&
			logged.text.includes("/lost-folder"), logged.text;
		assert ended.code < 0, `the server ended: ${logged.text}`;
		assert await until((): boolean => exists(kept)), logged.text;
		assert await until(
			(): boolean => screensOf(a, FIRST) > shots,
		), `no fresh screen after the restart: ${logged.text}`;
		assert await until((): boolean =>
			printed(a, FIRST).includes("stub claude --resume s1"),
		), `${printed(a, FIRST)} ${logged.text}`;
		typed(a, "printf 'at:%s:\\n' \"$PWD\"\r");
		assert await until((): boolean =>
			printed(a, FIRST).includes("/lost-folder:"),
		), `${printed(a, FIRST)} ${logged.text}`;
		await stopped(s, ended);
		cleanUp(socket);
		const _work = removeAll(`${dir}-work`);
	}

	test "a damaged kept workspace is set aside and the server starts fresh" {
		const socket = socketIn();
		const logged = new Logged();
		const state = `${socket.slice(0, socket.lastIndexOf("/"))}-state`;
		const kept = `${state}/workspace.bin`;
		assert mkdir(state).ok;
		assert writeFile(kept, "not a workspace").ok;
		const s = await serving({ ...setupAt(socket, logged), kept: kept });
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		assert lastPanes(a) == "1", lastPanes(a);
		assert exists(`${kept}.unread`) &&
			logged.text.includes("the kept workspace was not reopened"), logged.text;
		await stopped(s, ended);
		cleanUp(socket);
		const _state = removeAll(state);
	}
}
