import { ProgramNeed, ProgramState } from "../../vt/programStatus";
import { vtBuild } from "../../vt/vt";
import { PaneContext } from "../../workspace/paneContext";
import { Axis, Pane, PaneId, panes } from "../../workspace/tree";
import { CommandKind, EventKind, Tab } from "../../workspace/workspace";
import {
	Message,
	MessageKind,
	OLDEST_PROTOCOL,
	PROTOCOL_VERSION,
	ScreenFormat,
} from "../protocol";
import { screenText } from "../screenRig";
import {
	COLS,
	FIRST,
	Logged,
	Peer,
	ROWS,
	attached,
	cleanUp,
	ending,
	formatOf,
	kinds,
	latestContext,
	opened,
	printed,
	say,
	screenFor,
	serving,
	setupAt,
	socketIn,
	stopped,
	typed,
	until,
} from "./rig";
import { Server } from "./server";
import { start } from "./start";

when (!windows) {
	function layoutBeforeOpened(p: Peer, pane: PaneId): boolean {
		let at = p.got.findIndex(
			(m: Message): boolean =>
				m.kind == MessageKind.Event &&
				m.event.kind == EventKind.PaneOpened &&
				m.event.pane == pane,
		);
		while (at > 0) {
			at -= 1;
			const m = p.got[at];
			if (m.kind == MessageKind.Layout) {
				return m.tabs.some((t: Tab): boolean =>
					t.root.panes().some((leaf: Pane): boolean => leaf.id == pane),
				);
			}
			if (m.kind != MessageKind.Event && m.kind != MessageKind.Output) {
				return false;
			}
		}
		return false;
	}

	function textOf(m: Message | null, after: string): string {
		if (m === null || m.kind != MessageKind.Screen) { return "<no screen>"; }
		return screenText(m.format, m.bytes, m.cols, m.rows, after);
	}

	test "a fresh server welcomes a client, attaches it with a layout and a screen, and exits 0 with its last shell" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		assert a.got[0].kind == MessageKind.Welcome, kinds(a);
		const welcome = a.got[0];
		if (welcome.kind == MessageKind.Welcome) {
			assert welcome.vtBuild == vtBuild();
			assert welcome.version == PROTOCOL_VERSION;
		}
		const layout = a.got.find(
			(m: Message): boolean => m.kind == MessageKind.Layout,
		);
		assert layout !== undefined && layout.kind == MessageKind.Layout;
		if (layout !== undefined && layout.kind == MessageKind.Layout) {
			assert layout.tabs.length == 1;
		}
		const screen = screenFor(a, FIRST);
		assert formatOf(screen) == ScreenFormat.Native;
		if (screen !== null && screen.kind == MessageKind.Screen) {
			assert screen.cols == COLS && screen.rows == ROWS;
		}

		typed(a, "exit 0\r");
		assert await until((): boolean => ended.code >= 0), logged.text;
		assert ended.code == 0;
		assert a.got.some(
			(m: Message): boolean =>
				m.kind == MessageKind.Exited && m.pane == FIRST && m.code == 0,
		);
		assert a.got.some(
			(m: Message): boolean =>
				m.kind == MessageKind.Event && m.event.kind == EventKind.WorkspaceEmpty,
		), `broken=${a.broken}; seen=${kinds(a)}; server=${logged.text}`;
		assert await until((): boolean => a.closed);
		assert a.broken == "", a.broken;
		cleanUp(socket);
	}

	test "the first client of a fresh server sees its first shell's opening output, in its screen or as output" {
		const socket = socketIn();
		const logged = new Logged();
		const setup = setupAt(socket, logged);
		const s = await serving({
			...setup,
			launch: {
				...setup.launch,
				command: "printf 'opening%swords\\n' -; exec sh",
			},
		});
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		assert await until((): boolean =>
			textOf(screenFor(a, FIRST), printed(a, FIRST)).includes("opening-words")
		), `${textOf(screenFor(a, FIRST), "")} | ${printed(a, FIRST)} | ${kinds(a)}`;
		await stopped(s, ended);
		cleanUp(socket);
	}

	test "a client of an older protocol receives layouts with contexts it can decode" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		try {
			for (let v = OLDEST_PROTOCOL; v < PROTOCOL_VERSION; v++) {
				const a = await attached(socket, vtBuild(), v);
				const second = (v - OLDEST_PROTOCOL + 2) as PaneId;
				say(a, {
					kind: MessageKind.Command,
					command: {
						kind: CommandKind.Split,
						pane: FIRST,
						axis: v % 2 == 0 ? Axis.SideBySide : Axis.Stacked,
						before: false,
					},
				});
				assert await until(
					(): boolean =>
						a.broken != "" ||
						a.got.some(
							(m: Message): boolean =>
								m.kind == MessageKind.Layout &&
								m.contexts.some((c: PaneContext): boolean => c.pane == second),
						),
				), `protocol ${v}: ${kinds(a)} ${logged.text}`;
				assert a.broken == "", `protocol ${v}: ${a.broken}`;
				say(a, {
					kind: MessageKind.Command,
					command: { kind: CommandKind.ClosePane, pane: second },
				});
				assert await until((): boolean =>
					a.got.some(
						(m: Message): boolean =>
							m.kind == MessageKind.Event &&
							m.event.kind == EventKind.PaneClosed &&
							m.event.pane == second,
					),
				), `protocol ${v}: pane ${second as int32} did not close: ${kinds(a)}`;
				a.conn.close();
			}
		} finally {
			await stopped(s, ended);
			cleanUp(socket);
		}
	}

	test "a split from one client reaches every attached client as an event" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		const b = await attached(socket, vtBuild());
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
			(): boolean => opened(a, second) && opened(b, second),
		), logged.text;
		assert layoutBeforeOpened(a, second), kinds(a);
		assert layoutBeforeOpened(b, second), kinds(b);
		await stopped(s, ended);
		cleanUp(socket);
	}

	test "closing one reported pane keeps layouts valid for both attached clients" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		try {
			const a = await attached(socket, vtBuild());
			const b = await attached(socket, vtBuild());
			const second = 2 as PaneId;
			say(a, {
				kind: MessageKind.Command,
				command: {
					kind: CommandKind.Split,
					pane: FIRST,
					axis: Axis.SideBySide,
					before: false,
				},
			});
			assert await until((): boolean =>
				[a, b].every((p: Peer): boolean =>
					p.got.some(
						(m: Message): boolean =>
							m.kind == MessageKind.Layout &&
							m.contexts.some((c: PaneContext): boolean => c.pane == second),
					),
				),
			);
			say(a, {
				kind: MessageKind.Command,
				command: {
					kind: CommandKind.ClosePane,
					pane: second,
				},
			});
			assert await until(
				(): boolean =>
					a.broken != "" ||
					b.broken != "" ||
					[a, b].every((p: Peer): boolean =>
						p.got.some(
							(m: Message): boolean =>
								m.kind == MessageKind.Event &&
								m.event.kind == EventKind.PaneClosed &&
								m.event.pane == second,
						),
					),
			);
			assert a.broken == "" &&
				b.broken == "", `${a.broken}/${b.broken}; ${logged.text}`;
			assert !a.closed && !b.closed;
		} finally {
			await stopped(s, ended);
			cleanUp(socket);
		}
	}

	test "a client that leaves keeps its shell, and the next one restores the screen, alternate screen included" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const a = await attached(socket, vtBuild());
		typed(a, "printf 'kept%stext\\n' -\r");
		assert await until((): boolean => printed(a, FIRST).includes("kept-text"));
		a.conn.close();
		assert await until((): boolean => s.clients.length == 0);

		const native = await attached(socket, vtBuild());
		const shot = screenFor(native, FIRST);
		assert formatOf(shot) == ScreenFormat.Native;
		assert textOf(shot, "").includes("kept-text"), textOf(shot, "");

		const other = await attached(socket, "another libghostty-vt build");
		const replayed = screenFor(other, FIRST);
		assert formatOf(replayed) == ScreenFormat.VtBytes;
		assert textOf(replayed, "").includes("kept-text"), textOf(replayed, "");

		typed(
			native,
			"printf 'under%salt\\n' -; printf '\\033[?1049h\\033[2J\\033[Hon%salt' -\r",
		);
		assert await until((): boolean =>
			printed(native, FIRST).includes("on-alt"),
		);
		native.conn.close();
		other.conn.close();
		const full = await attached(socket, vtBuild());
		const alt = screenFor(full, FIRST);
		assert formatOf(alt) == ScreenFormat.Native;
		const onAlt = textOf(alt, "");
		assert onAlt.includes("on-alt") && !onAlt.includes("under-alt"), onAlt;
		const left = textOf(alt, "\x1b[?1049l");
		assert left.includes("under-alt") &&
			left.includes("kept-text") &&
			!left.includes("on-alt"), left;
		await stopped(s, ended);
		cleanUp(socket);
	}

	test "reported programs survive native and replay reattach and clear for every client" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		try {
			const a = await attached(socket, vtBuild());
			typed(a, "printf '\\033]7501;state=blocked:kind=question:" +
				"app=build:title=QnVpbGQ=:msg=V2hpY2ggdGFyZ2V0Pw==\\007'\r");
			assert await until((): boolean =>
				(latestContext(a)?.programs.length ?? 0) == 1), kinds(a);
			const before = latestContext(a);
			assert before !== null && before.folder != "";
			a.conn.close();
			assert await until((): boolean => s.clients.length == 0);
			const native = await attached(socket, vtBuild());
			const replay = await attached(socket, "another native VT build");
			for (const p of [native, replay]) {
				assert await until((): boolean =>
					(latestContext(p)?.programs.length ?? 0) == 1), kinds(p);
				const context = latestContext(p);
				assert context !== null;
				if (context !== null) {
					const report = context.programs[0];
					assert report.state == ProgramState.Blocked;
					assert report.need == ProgramNeed.Question;
					assert report.app == "build" && report.title == "Build";
					assert report.message == "Which target?";
				}
			}
			typed(native, "printf '\\033]7501;state=clear\\007'\r");
			assert await until((): boolean =>
				latestContext(native)?.programs.length == 0 &&
				latestContext(replay)?.programs.length == 0);
		} finally {
			await stopped(s, ended);
			cleanUp(socket);
		}
	}

	test "a second server refuses to start while the first answers" {
		const socket = socketIn();
		const logged = new Logged();
		const s = await serving(setupAt(socket, logged));
		const ended = ending(s);
		const second = await Server.start(setupAt(socket, logged));
		assert !second.ok;
		if (!second.ok) {
			assert second.error ==
				`a server already answers at ${socket}`, second.error;
		}
		const a = await attached(socket, vtBuild());
		assert a.got[0].kind == MessageKind.Welcome;
		await stopped(s, ended);
		cleanUp(socket);
	}
}
