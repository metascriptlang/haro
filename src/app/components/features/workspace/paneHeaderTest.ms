import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { View } from "../../../../../../neon/src/components/primitives";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, fireEventWith, mockHost, mockNode, mockToString, render,
} from "../../../../../../neon/src/render/host";
import {
	AppCommand, AppCommandKind, Axis, FrameView, HostId, HostPane, PaneId,
	ProgramNeed, ProgramState, SidebarHost, SidebarTab, CHROME_IDLE,
	DEFAULT_FRAME_LOOK, ICON_CLOSE, ICON_SPLIT_DOWN, ICON_SPLIT_RIGHT,
	ICON_UNZOOM, ICON_ZOOM, paneHeaderRows,
} from "../../../../surface/surface";
import { eventNodes, mockSurface } from "../../../surfaceTestSupport";
import { stylesIn } from "./chromeTestSupport";
import { PaneFrame } from "./paneFrame";
import { pressIcon, twoPanes } from "./paneTestSupport";

test "headers consume only the rows the stacked divider reserves" {
	const h = mockSurface();
	const frame: FrameView = { ...h.frame(), look: DEFAULT_FRAME_LOOK,
		layout: { ...h.frame().layout, divider: { cols: 1, rows: 1 } } };
	assert paneHeaderRows(frame) == 1;
	assert paneHeaderRows({ ...frame,
		layout: { ...frame.layout, divider: { cols: 1, rows: 2 } } }) == 2;
	assert paneHeaderRows({ ...frame,
		look: { ...frame.look, headers: null } }) == 1;
	assert paneHeaderRows({ ...frame,
		look: { ...frame.look, headers: false } }) == 0;
	assert paneHeaderRows({ ...frame,
		layout: { ...frame.layout, divider: { cols: 0, rows: 0 } } }) == 0;
}

test "a hovered pane header offers split, zoom and close of that pane" {
	const [frame, setFrame] = createSignal<FrameView>(twoPanes());
	const h = mockSurface();
	h.frame = frame;
	const commands: AppCommand[] = [];
	h.run = (c: AppCommand): void => { commands.push(c); };
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert !mockToString(root).includes(ICON_SPLIT_RIGHT);
		const headers = eventNodes(root, "onPointerEnter");
		assert headers.length == 2;
		fireEventWith(headers[1], "onPointerEnter", neonEvent("pointerenter"));
		flush();
		assert mockToString(headers[1]).includes(ICON_SPLIT_RIGHT);
		assert !mockToString(headers[0]).includes(ICON_SPLIT_RIGHT);
		const second: HostPane = { host: 7 as HostId, pane: 2 as PaneId };
		pressIcon(headers[1], ICON_SPLIT_RIGHT);
		pressIcon(headers[1], ICON_SPLIT_DOWN);
		pressIcon(headers[1], ICON_ZOOM);
		pressIcon(headers[1], ICON_CLOSE);
		assert commands.length == 4;
		const right = commands[0];
		assert right.kind == AppCommandKind.SplitPane;
		if (right.kind == AppCommandKind.SplitPane) {
			assert right.axis == Axis.SideBySide && !right.before &&
				right.pane == second;
		}
		const down = commands[1];
		assert down.kind == AppCommandKind.SplitPane;
		if (down.kind == AppCommandKind.SplitPane) {
			assert down.axis == Axis.Stacked && !down.before && down.pane == second;
		}
		const zoom = commands[2];
		assert zoom.kind == AppCommandKind.ZoomPane;
		if (zoom.kind == AppCommandKind.ZoomPane) { assert zoom.pane == second; }
		const close = commands[3];
		assert close.kind == AppCommandKind.ClosePane;
		if (close.kind == AppCommandKind.ClosePane) { assert close.pane == second; }
		setFrame({ ...frame(), layout: { ...frame().layout, zoomed: true } });
		flush();
		assert mockToString(headers[1]).includes(ICON_UNZOOM);
		assert !mockToString(headers[1]).includes(ICON_ZOOM);
		fireEventWith(headers[1], "onPointerLeave", neonEvent("pointerleave"));
		flush();
		assert !mockToString(root).includes(ICON_UNZOOM);
	} finally { dispose(); }
}

test "a pane title shows its path from ~, marks a working agent and nothing for an idle one" {
	const [state, setState] = createSignal<ProgramState>(ProgramState.Idle);
	const h = mockSurface();
	const [frame, _setFrame] = createSignal<FrameView>({
		host: 7 as HostId, inset: 4, look: DEFAULT_FRAME_LOOK,
		layout: {
			cols: 80, rows: 25, divider: { cols: 1, rows: 1 },
			focused: 1 as PaneId, zoomed: false,
			panes: [{ id: 1 as PaneId, rect: { x: 0, y: 0, cols: 80, rows: 25 } }],
			lines: [], segments: [], titles: [],
		},
	});
	h.frame = frame;
	h.hosts = accessor((): SidebarHost[] => {
		const tab: SidebarTab = {
			id: 1, session: 1, title: "shell", active: true, attention: false,
			panes: [{ id: 1, title: "shell", cwd: "/Users/me/src", branch: "",
				focused: true, badge: "", argv: [] }],
		};
		return [{
			home: "/Users/me",
			id: 7, label: "local", state: "", latency: "", reason: "",
			header: true, shown: true, live: true, tabs: [tab],
			sessions: [{ id: 1, name: "Work", named: true, cwd: "", detail: "",
				upstream: "", ahead: 0, behind: 0, syncing: false, active: true,
				tabs: [tab] }],
			agents: [{
				id: "", pane: 1, session: 1, sessionName: "Work", repo: "",
				title: "task", app: "Pi", state: state(), need: ProgramNeed.None,
				progress: -1, message: "", focused: true,
			}],
			metadataError: "",
		}];
	});
	const root = mockNode("root");
	const dispose = render(element(<PaneFrame haro={h}
		pane={(at: HostPane): NeonNode => <View style={{ flexGrow: 1 }} />} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert !stylesIn(root).some((s: Style): boolean =>
			s.borderColor == CHROME_IDLE ||
			(s.transform?.startsWith("rotate(") ?? false)), mockToString(root);
		assert mockToString(root).includes("~/src") &&
			!mockToString(root).includes("/Users/me"),
			mockToString(root);
		setState(ProgramState.Working);
		flush();
		const turn = (): string => stylesIn(root)
			.map((s: Style): string => s.transform ?? "")
			.filter((t: string): boolean => t.startsWith("rotate(")).join(",");
		const first = turn();
		assert first != "", mockToString(root);
		const start = performance.now();
		while (turn() == first && performance.now() - start < 2000) {
			await sleepAsync(10);
			flush();
		}
		assert turn() != first, "the spinner did not turn";
	} finally { dispose(); }
}
