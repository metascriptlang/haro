import { readFile } from "std/fs";
import { accessor, createSignal } from "../../../neon/src/core/signal";
import { View } from "../../../neon/src/components/primitives";
import { NeonNode } from "../../../neon/src/render/node";
import { flush } from "../../../neon/src/core/runtime";
import { element } from "../../../neon/src/macros/ui/element";
import { neonEvent } from "../../../neon/src/render/event";
import {
	HostNode, fireEventWith, mockHost, mockNode, mockToString, render,
} from "../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, Axis, ClosePrompt, FrameView, HostDialogView, HostId,
	HostPane, NoticeView, PaneId, DEFAULT_FRAME_LOOK,
} from "../surface/surface";
import { eventNodes, mockSurface, namedButton } from "./surfaceTestSupport";
import { PaneFrame } from "./components/features/workspace/paneFrame";
import {
	Closing, ConfirmModel, ask, closePrompt, dismiss, open,
} from "./components/features/confirm/confirmModel";
import { ConfirmClose } from "./components/features/confirm/confirmClose";
import {
	HostAsk, HostDialogModel, askForget, askPick, hostDialogView, open,
	step,
} from "./components/features/hosts/hostDialogModel";
import { HostDialog } from "./components/features/hosts/hostDialog";
import {
	NoticeModel, dismissNotice, noticeView, open, showNotice,
} from "./components/features/notice/noticeModel";
import { Notice } from "./components/features/notice/notice";

test "close confirmation dispatches while still visible and only the dispatcher dismisses it" {
	const c = ConfirmModel.open();
	c.ask({ what: Closing.Pane, program: "vim", count: 1 }, 8, 800);
	const h = mockSurface();
	h.closePrompt = accessor((): ClosePrompt => c.closePrompt());
	const commands: AppCommand[] = [];
	let dismissOnCommand = false;
	h.run = (command: AppCommand): void => {
		assert c.visible(), "the view hid the confirmation before dispatch";
		commands.push(command);
		if (dismissOnCommand) { c.dismiss(); }
	};
	const root = mockNode("root");
	const dispose = render(element(<ConfirmClose haro={h} />), mockHost(), root as unknown as HostNode);
	try {
		assert mockToString(root).includes("vim is still running");
		fireEventWith(namedButton(root, "Close (Enter)"), "onPress", neonEvent("click"));
		flush();
		assert commands.length == 1 && commands[0].kind == AppCommandKind.ConfirmClose;
		assert c.visible();
		const card = eventNodes(root, "onKeyDown")[0];
		const enter = neonEvent("keydown");
		enter.code = "Enter";
		enter.mods = 1;
		fireEventWith(card, "onKeyDown", enter);
		flush();
		assert commands.length == 1;
		enter.mods = 0;
		fireEventWith(card, "onKeyDown", enter);
		flush();
		assert commands.length == 2 && commands[1].kind == AppCommandKind.ConfirmClose;
		const escape = neonEvent("keydown");
		escape.code = "Escape";
		fireEventWith(card, "onKeyDown", escape);
		flush();
		assert commands.length == 3 && commands[2].kind == AppCommandKind.CancelClose;
		assert c.visible();
		dismissOnCommand = true;
		fireEventWith(namedButton(root, "Cancel (Esc)"), "onPress", neonEvent("click"));
		flush();
		assert !c.visible();
		assert !mockToString(root).includes("vim is still running");
	} finally { dispose(); }
}

test "host navigation and selection emit typed commands without changing the query model" {
	const d = HostDialogModel.open();
	d.askPick([{ id: 7, label: "first", state: "" }, { id: 9, label: "second", state: "offline" }]);
	const h = mockSurface();
	h.hostDialog = accessor((): HostDialogView => d.hostDialogView());
	const commands: AppCommand[] = [];
	h.run = (command: AppCommand): void => { commands.push(command); };
	const root = mockNode("root");
	const dispose = render(element(<HostDialog haro={h} />), mockHost(), root as unknown as HostNode);
	try {
		const card = eventNodes(root, "onKeyDown")[0];
		const key = neonEvent("keydown");
		key.code = "ArrowDown";
		fireEventWith(card, "onKeyDown", key);
		flush();
		assert d.picked() == 0;
		assert commands[0].kind == AppCommandKind.StepHostChoice;
		if (commands[0].kind == AppCommandKind.StepHostChoice) { assert commands[0].by == 1; }
		d.step(1);
		flush();
		assert d.picked() == 1;
		assert mockToString(root).includes("> second (offline)"), mockToString(root);
		key.code = "Enter";
		fireEventWith(card, "onKeyDown", key);
		flush();
		assert commands[1].kind == AppCommandKind.ChooseHost;
		if (commands[1].kind == AppCommandKind.ChooseHost) { assert commands[1].host == (9 as HostId); }
		assert d.ask() == HostAsk.Pick;
		d.askForget([{ id: 7, label: "first", state: "" }]);
		flush();
		assert mockToString(root).includes("Remove remote host");
		const choice = eventNodes(root, "onPointerDown").filter((n): boolean =>
			mockToString(n).includes("first") && !mockToString(n).includes("Remove remote host"));
		assert choice.length == 1;
		fireEventWith(choice[0], "onPointerDown", neonEvent("pointerdown"));
		flush();
		assert commands[2].kind == AppCommandKind.ChooseHost;
		if (commands[2].kind == AppCommandKind.ChooseHost) { assert commands[2].host == (7 as HostId); }
		key.code = "Escape";
		fireEventWith(card, "onKeyDown", key);
		flush();
		assert commands[3].kind == AppCommandKind.DismissHostDialog;
		assert d.ask() == HostAsk.Forget;
	} finally { dispose(); }
}

test "a notice press dispatches its host-qualified pane and waits for the command to hide it" {
	const n = NoticeModel.open();
	n.showNotice("failure", 40);
	const pane: HostPane = { host: 7 as HostId, pane: 2 as PaneId };
	const h = mockSurface();
	h.notice = (at: HostPane): NoticeView | null => {
		assert at.host == pane.host && at.pane == pane.pane;
		return n.noticeView();
	};
	const commands: AppCommand[] = [];
	let apply = false;
	h.run = (c: AppCommand): void => {
		commands.push(c);
		if (apply) { n.dismissNotice(); }
	};
	const root = mockNode("root");
	const dispose = render(element(<Notice haro={h} pane={pane} />), mockHost(), root as unknown as HostNode);
	try {
		assert mockToString(root).includes("failure");
		const row = eventNodes(root, "onPointerDown")[0];
		fireEventWith(row, "onPointerDown", neonEvent("pointerdown"));
		flush();
		assert n.shown();
		assert commands.length == 1 && commands[0].kind == AppCommandKind.DismissNotice;
		if (commands[0].kind == AppCommandKind.DismissNotice) {
			assert commands[0].pane.host == pane.host && commands[0].pane.pane == pane.pane;
		}
		apply = true;
		fireEventWith(row, "onPointerDown", neonEvent("pointerdown"));
		flush();
		assert !n.shown() && !mockToString(root).includes("failure");
	} finally { dispose(); }
}

test "a frame dispatches hosted focus and drag commands from live value snapshots" {
	const initial: FrameView = {
		host: 7 as HostId, inset: 0, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 81, rows: 25, divider: { cols: 1, rows: 1 }, focused: 2 as PaneId,
			panes: [
				{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 40, rows: 25 } },
				{ id: 2 as PaneId, rect: { x: 41, y: 0, cols: 40, rows: 25 } },
			],
			lines: [{ axis: Axis.SideBySide, rect: { x: 0, y: 0, cols: 81, rows: 25 }, at: 40, before: 1 as PaneId }],
			segments: [{ axis: Axis.SideBySide, x: 40, y: 0, length: 25, glyphs: "│", focused: true, line: 0, joinsBefore: false, joinsAfter: false }],
			titles: [{ pane: 1 as PaneId, x: 0, y: 0, text: "first", focused: false }],
		},
	};
	const [frame, setFrame] = createSignal<FrameView>(initial);
	const h = mockSurface();
	h.frame = frame;
	const commands: AppCommand[] = [];
	const built: HostPane[] = [];
	h.run = (c: AppCommand): void => { commands.push(c); };
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h} pane={(at: HostPane): NeonNode => {
		built.push(at);
		return <View />;
	}} />), mockHost(), root as unknown as HostNode);
	try {
		assert built.length == 2 && built[0].host == (7 as HostId);
		const pressed = eventNodes(root, "onPointerDown");
		assert pressed.length == 3;
		fireEventWith(pressed[1], "onPointerDown", neonEvent("pointerdown"));
		assert commands.length == 0;
		fireEventWith(pressed[0], "onPointerDown", neonEvent("pointerdown"));
		assert commands.length == 1;
		for (const c of commands) {
			assert c.kind == AppCommandKind.FocusPane;
			if (c.kind == AppCommandKind.FocusPane) { assert c.pane.host == (7 as HostId) && c.pane.pane == (1 as PaneId); }
		}
		const down = neonEvent("pointerdown");
		down.x = 325;
		down.locationX = 5;
		fireEventWith(pressed[2], "onPointerDown", down);
		const move = neonEvent("pointermove");
		move.pressed = true;
		move.x = 345;
		const target = eventNodes(root, "onPointerMove")[0];
		fireEventWith(target, "onPointerMove", move);
		assert commands[1].kind == AppCommandKind.MoveDivider;
		if (commands[1].kind == AppCommandKind.MoveDivider) {
			assert commands[1].host == (7 as HostId) && commands[1].pane == (1 as PaneId);
			assert commands[1].axis == Axis.SideBySide && commands[1].by == 3;
		}
		assert frame().layout.lines[0].at == 40;
		setFrame({ ...initial, layout: { ...initial.layout, lines: [{ ...initial.layout.lines[0], at: 43 }] } });
		flush();
		move.x = 315;
		fireEventWith(target, "onPointerMove", move);
		assert commands[2].kind == AppCommandKind.MoveDivider;
		if (commands[2].kind == AppCommandKind.MoveDivider) { assert commands[2].by == -4; }
		setFrame({ ...initial, layout: { ...initial.layout, lines: [], segments: [] } });
		flush();
		fireEventWith(target, "onPointerMove", move);
		assert commands.length == 3;
		setFrame(initial);
		flush();
		fireEventWith(eventNodes(root, "onPointerDown")[2], "onPointerDown", down);
		setFrame({ ...initial, host: 9 as HostId });
		flush();
		assert built.length == 4 && built[2].host == (9 as HostId);
		fireEventWith(target, "onPointerMove", move);
		assert commands.length == 3;
		fireEventWith(eventNodes(root, "onPointerDown")[0], "onPointerDown", neonEvent("pointerdown"));
		assert commands[3].kind == AppCommandKind.FocusPane;
		if (commands[3].kind == AppCommandKind.FocusPane) { assert commands[3].pane.host == (9 as HostId); }
	} finally { dispose(); }
}

test "dialog and notice snapshots do not expose their mutable model arrays" {
	const c = ConfirmModel.open();
	c.ask({ what: Closing.Pane, program: "vim", count: 1 }, 8, 800);
	flush();
	const prompt = c.closePrompt();
	prompt.lines[0].text = "changed";
	assert c.lines()[0].text == "vim is still running";
	const d = HostDialogModel.open();
	d.askPick([{ id: 7, label: "first", state: "" }]);
	flush();
	const hosts = d.hostDialogView();
	hosts.choices[0].label = "changed";
	assert d.choices()[0].id == 7 && d.choices()[0].label == "first";
	const n = NoticeModel.open();
	n.showNotice("original", 40);
	flush();
	const notice = n.noticeView();
	notice.rows[0] = "changed";
	assert n.rows.at(0) == "original";
}

function importsChecked(file: string, line: string, checked: string[]): boolean {
	const from = line.split(" from \"")[1].split("\"")[0];
	const folder = file.slice(0, file.lastIndexOf("/"));
	return from.startsWith("./") &&
		checked.includes(`${folder}/${from.slice(2)}.ms`);
}

test "replaceable dialog and notice modules import only the public surface and Neon" {
	const checked = [
		"src/app/components/features/confirm/confirmClose.ms",
		"src/app/components/features/hosts/hostDialog.ms",
		"src/app/components/features/notice/notice.ms",
		"src/app/components/features/workspace/paneFrame.ms",
		"src/app/components/features/workspace/paneGeometry.ms",
		"src/app/components/features/workspace/dividerDrag.ms",
		"src/app/components/features/workspace/paneHeader.ms",
	];
	for (const file of checked) {
		const source = readFile(file);
		assert source.ok;
		if (!source.ok) { return; }
		for (const line of source.value.split("\n")) {
			if (line.includes(" from \"")) {
				assert line.includes("neon/") || line.includes("surface/surface") ||
					importsChecked(file, line, checked), line;
			}
		}
	}
}
