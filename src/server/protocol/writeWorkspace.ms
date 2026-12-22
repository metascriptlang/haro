import { Node, NodeKind, Pane } from "../../workspace/tree";
import {
	CommandKind,
	EventKind,
	WorkspaceCommand,
	WorkspaceEvent,
} from "../../workspace/workspace";
import { MAX_TREE_DEPTH } from "./message";
import { SWAP_PANES_PROTOCOL, focusesFrom, splitsBefore } from "./version";
import {
	Writer,
	f64,
	flag,
	i32,
	i64,
	needsPeer,
	optionalPane,
	optionalTab,
	optionalText,
	pane,
	rect,
	tab,
	text,
	u32,
	u8,
} from "./writer";

function leaf(this w: Writer, p: Pane): void {
	w.pane(p.id);
	w.optionalPane(p.origin);
	w.i64(p.focusedAt);
	w.rect(p.rect);
}

export function node(this w: Writer, n: Node, depth: int32): void {
	if (depth > MAX_TREE_DEPTH) {
		w.tooDeep = true;
		return;
	}
	w.u8(n.kind as uint8);
	if (n.kind == NodeKind.Pane) {
		w.leaf(n.pane);
		return;
	}
	w.u8(n.split.axis as uint8);
	w.f64(n.split.ratio);
	w.node(n.split.first, depth + 1);
	w.node(n.split.second, depth + 1);
}

export function command(this w: Writer, c: WorkspaceCommand): void {
	w.u8(c.kind as uint8);
	match (c.kind) {
		CommandKind.NewTab => {},
		CommandKind.CloseTab => w.tab(c.tab),
		CommandKind.GotoTab => w.i32(c.index),
		CommandKind.CycleTab => w.i32(c.by),
		CommandKind.MoveTab => w.i32(c.by),
		CommandKind.RenameTab => {
			w.tab(c.tab);
			w.optionalText(c.title);
		},
		CommandKind.Split => {
			w.pane(c.pane);
			w.u8(c.axis as uint8);
			if (splitsBefore(w.version)) {
				w.flag(c.before);
			} else if (c.before) {
				w.newerThanPeer = true;
			}
		},
		CommandKind.ClosePane => w.pane(c.pane),
		CommandKind.FocusPane => w.pane(c.pane),
		CommandKind.FocusDirection => {
			w.u8(c.direction as uint8);
			if (focusesFrom(w.version)) {
				w.optionalPane(c.from);
			} else if (c.from !== null) {
				w.newerThanPeer = true;
			}
		},
		CommandKind.CyclePane => w.i32(c.by),
		CommandKind.Resize => {
			w.u8(c.direction as uint8);
			w.i32(c.cells);
		},
		CommandKind.MoveDivider => {
			w.pane(c.pane);
			w.u8(c.axis as uint8);
			w.i32(c.by);
		},
		CommandKind.ToggleZoom => {},
		CommandKind.Fit => {},
		CommandKind.NewSession => w.optionalText(c.name),
		CommandKind.SelectSession => w.i32(c.session as int32),
		CommandKind.RenameSession => {
			w.i32(c.session as int32);
			w.text(c.name);
		},
		CommandKind.SelectTab => w.tab(c.tab),
		CommandKind.SwapPanes => {
			w.needsPeer(SWAP_PANES_PROTOCOL);
			w.pane(c.pane);
			w.pane(c.active);
		},
	}
}

export function event(this w: Writer, e: WorkspaceEvent): void {
	w.u8(e.kind as uint8);
	match (e.kind) {
		EventKind.PaneClosed => w.pane(e.pane),
		EventKind.TabsChanged => {
			w.u32(e.tabs.length as uint32);
			for (const entry of e.tabs) {
				w.tab(entry.id);
				w.optionalText(entry.title);
			}
			w.optionalTab(e.active);
		},
		EventKind.PaneOpened => {
			w.pane(e.pane);
			w.tab(e.tab);
			w.optionalPane(e.origin);
			w.rect(e.rect);
		},
		EventKind.PaneResized => {
			w.pane(e.pane);
			w.rect(e.rect);
		},
		EventKind.ZoomChanged => {
			w.tab(e.tab);
			w.optionalPane(e.pane);
		},
		EventKind.FocusChanged => w.pane(e.pane),
		EventKind.WorkspaceEmpty => {},
	}
}
