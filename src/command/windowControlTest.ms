import { removeAll } from "std/fs";
import { dirname, join } from "std/fs/path";
import { tmpDir } from "std/os";
import { env } from "std/process";
import { HostAsk } from "../surface/dialog";
import { DEFAULT_FRAME_LOOK } from "../surface/frame";
import { HostId } from "../workspace/hosted";
import { PaneId } from "../workspace/tree";
import { AppCommand, AppCommandKind } from "./command";
import {
	WindowControl, WindowTarget, askWindow, findWindow, listenWindow,
	windowPid, windowSocket,
} from "./windowControl";
import { WindowReply, WindowReplyKind, WindowRequestKind, WindowStatus } from "./windowWire";

function snapshot(): WindowStatus {
	return {
		pid: windowPid(), hosts: [], sidebarCols: 22,
		frame: {
			host: 0 as HostId,
			layout: {
				cols: 80, rows: 24, divider: { cols: 1, rows: 1 }, focused: 0 as PaneId, zoomed: false,
				panes: [], lines: [], segments: [], titles: [],
			},
			look: { ...DEFAULT_FRAME_LOOK, gapPixels: 1.25 }, inset: 0.5,
		},
		theme: { foreground: "#fff", background: "#000", accent: "#0af", dim: "#777" },
		closePrompt: false,
		hostDialog: {
			ask: HostAsk.Closed, choices: [], picked: 0,
			error: "", label: "", address: "",
		},
	};
}

function socketIn(name: string): string {
	return join(join(tmpDir(), `hw-${windowPid()}-${Date.now()}-${name}`), "s");
}

function noShot(path: string, done: (reply: WindowReply) => void): void {
	done({ kind: WindowReplyKind.Failed, message: "no frame in this test" });
}

function serving(path: string, target: WindowTarget): WindowControl {
	const got = listenWindow(path, target);
	if (!got.ok) { throw new Error(got.error); }
	return got.value;
}

when (c) {
	test "window control returns copied public status and dispatches the typed command" {
		const path = socketIn("roundtrip");
		let command: AppCommand | null = null;
		const s = serving(path, {
			status: snapshot,
			run: (c: AppCommand): void => { command = c; },
			shot: noShot,
		});
		try {
			const status = await askWindow(path, { kind: WindowRequestKind.Status });
			assert status.ok, status.ok ? "" : status.error;
			if (status.ok) {
				const got = status.value;
				assert got.kind == WindowReplyKind.Status;
				if (got.kind == WindowReplyKind.Status) {
					assert got.status.pid == windowPid();
					assert got.status.frame.inset == 0.5;
					assert got.status.frame.look.gapPixels == 1.25;
					assert got.status.sidebarCols == 22;
				}
			}
			const wanted: AppCommand = { kind: AppCommandKind.ClosePane, pane: null };
			const accepted = await askWindow(path, { kind: WindowRequestKind.Run, command: wanted });
			assert accepted.ok, accepted.ok ? "" : accepted.error;
			if (accepted.ok) {
				assert accepted.value.kind == WindowReplyKind.Accepted;
			}
			const ran = command;
			assert ran !== null;
			if (ran !== null) { assert JSON.stringify(ran) == JSON.stringify(wanted); }
		} finally {
			s.close();
			const _removed = removeAll(dirname(path));
		}
	}

	test "an accepted command can close its listener without losing its reply" {
		const path = socketIn("close");
		let listener: WindowControl | null = null;
		const s = serving(path, {
			status: snapshot,
			run: (c: AppCommand): void => {
				const active = listener;
				if (active !== null) { active.close(); }
			},
			shot: noShot,
		});
		listener = s;
		try {
			const got = await askWindow(path, {
				kind: WindowRequestKind.Run, command: { kind: AppCommandKind.CloseWindow },
			});
			assert got.ok, got.ok ? "" : got.error;
			const gone = await askWindow(path, { kind: WindowRequestKind.Status });
			assert !gone.ok;
		} finally {
			s.close();
			const _removed = removeAll(dirname(path));
		}
	}

	test "a shot is answered after the window draws, and a relative path is refused" {
		const path = socketIn("shot");
		const s = serving(path, {
			status: snapshot,
			run: (c: AppCommand): void => {},
			shot: (to: string, done: (reply: WindowReply) => void): void => {
				const _later = setTimeout((): void => { done({ kind: WindowReplyKind.Shot, path: to, width: 4, height: 2 }); }, 50);
			},
		});
		try {
			const got = await askWindow(path, { kind: WindowRequestKind.Shot, path: "/tmp/haro-shot.png" });
			assert got.ok, got.ok ? "" : got.error;
			if (got.ok) {
				const r = got.value;
				assert r.kind == WindowReplyKind.Shot && r.path == "/tmp/haro-shot.png" && r.width == 4;
			}
			const relative = await askWindow(path, { kind: WindowRequestKind.Shot, path: "shot.png" });
			assert !relative.ok && relative.error.includes("absolute path"), relative.ok ? "accepted" : relative.error;
		} finally {
			s.close();
			const _removed = removeAll(dirname(path));
		}
	}

	test "window discovery refuses missing or ambiguous windows without starting one" {
		const base = dirname(socketIn("discover"));
		const saved = env.get("HARO_SOCKET");
		let first: WindowControl | null = null;
		let second: WindowControl | null = null;
		env.set("HARO_SOCKET", join(base, "backend.sock"));
		try {
			const missing = await findWindow(null);
			assert !missing.ok && missing.error.includes("no running");
			const target: WindowTarget = { status: snapshot, run: (c: AppCommand): void => {}, shot: noShot };
			first = serving(windowSocket(7), target);
			const single = await findWindow(null);
			assert single.ok && single.value == windowSocket(7);
			second = serving(windowSocket(8), target);
			const many = await findWindow(null);
			assert !many.ok && many.error.includes("--window PID");
			const chosen = await findWindow(7);
			assert chosen.ok && chosen.value == windowSocket(7);
			const invalid = await findWindow(0);
			assert !invalid.ok;
		} finally {
			const a = first;
			const b = second;
			if (a !== null) { a.close(); }
			if (b !== null) { b.close(); }
			if (saved == "") { env.delete("HARO_SOCKET"); }
			else { env.set("HARO_SOCKET", saved); }
			const _removed = removeAll(base);
		}
	}
}
