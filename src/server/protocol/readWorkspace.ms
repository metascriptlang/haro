import {
	Axis,
	Node,
	NodeKind,
	Pane,
	SessionId,
} from "../../workspace/tree";
import {
	CommandKind,
	Direction,
	EventKind,
	TabEntry,
	WorkspaceCommand,
	WorkspaceEvent,
} from "../../workspace/workspace";
import { MAX_TREE_DEPTH, ProtocolError } from "./message";
import {
	Reader,
	count,
	f64,
	flag,
	i32,
	i64,
	memberOf,
	optionalPane,
	optionalTab,
	optionalText,
	pane,
	rect,
	tab,
	text,
	u8,
} from "./reader";
import { focusesFrom, splitsBefore, swapsPanes } from "./version";

export const AXES: Axis[] = [Axis.SideBySide, Axis.Stacked];
export const NODE_KINDS: NodeKind[] = [NodeKind.Pane, NodeKind.Split];
export const DIRECTIONS: Direction[] = [
	Direction.Left,
	Direction.Right,
	Direction.Up,
	Direction.Down,
];
export const COMMAND_KINDS: CommandKind[] = [
	CommandKind.NewTab,
	CommandKind.CloseTab,
	CommandKind.GotoTab,
	CommandKind.CycleTab,
	CommandKind.MoveTab,
	CommandKind.RenameTab,
	CommandKind.Split,
	CommandKind.ClosePane,
	CommandKind.FocusPane,
	CommandKind.FocusDirection,
	CommandKind.CyclePane,
	CommandKind.Resize,
	CommandKind.MoveDivider,
	CommandKind.ToggleZoom,
	CommandKind.Fit,
	CommandKind.NewSession,
	CommandKind.SelectSession,
	CommandKind.RenameSession,
	CommandKind.SelectTab,
	CommandKind.SwapPanes,
];
export const EVENT_KINDS: EventKind[] = [
	EventKind.PaneClosed,
	EventKind.TabsChanged,
	EventKind.PaneOpened,
	EventKind.PaneResized,
	EventKind.ZoomChanged,
	EventKind.FocusChanged,
	EventKind.WorkspaceEmpty,
];

function axis(this r: Reader): Result<Axis, ProtocolError> {
	return memberOf(AXES, try r.u8(), ProtocolError.UnknownAxis);
}

function direction(this r: Reader): Result<Direction, ProtocolError> {
	return memberOf(DIRECTIONS, try r.u8(), ProtocolError.UnknownDirection);
}

export function session(this r: Reader): Result<SessionId, ProtocolError> {
	const id = try r.i32();
	if (id < 1) { return Result.err(ProtocolError.InvalidSession); }
	return Result.ok(id as SessionId);
}

function leaf(this r: Reader): Result<Pane, ProtocolError> {
	const id = try r.pane();
	const origin = try r.optionalPane();
	const focusedAt = try r.i64();
	const placed = try r.rect();
	return Result.ok({
		id: id,
		origin: origin,
		focusedAt: focusedAt,
		rect: placed,
	});
}

export function node(
	this r: Reader,
	depth: int32,
): Result<Node, ProtocolError> {
	if (depth > MAX_TREE_DEPTH) {
		return Result.err(ProtocolError.TreeTooDeep);
	}
	const kind = try memberOf(
		NODE_KINDS,
		try r.u8(),
		ProtocolError.UnknownNodeKind,
	);
	if (kind == NodeKind.Pane) {
		const leaf = try r.leaf();
		return Result.ok({ kind: NodeKind.Pane, pane: leaf });
	}
	const along = try r.axis();
	const ratio = try r.f64();
	if (!(ratio >= 0 && ratio <= 1)) {
		return Result.err(ProtocolError.RatioOutOfRange);
	}
	const first = try r.node(depth + 1);
	const second = try r.node(depth + 1);
	return Result.ok({
		kind: NodeKind.Split,
		split: { axis: along, ratio: ratio, first: first, second: second },
	});
}

export function command(
	this r: Reader,
): Result<WorkspaceCommand, ProtocolError> {
	const kind = try memberOf(
		COMMAND_KINDS,
		try r.u8(),
		ProtocolError.UnknownCommand,
	);
	return match (kind) {
		CommandKind.NewSession => {
			const name = try r.optionalText();
			Result.ok({ kind: CommandKind.NewSession, name: name })
		},
		CommandKind.SelectSession => {
			const id = try r.session();
			Result.ok({ kind: CommandKind.SelectSession, session: id })
		},
		CommandKind.RenameSession => {
			const id = try r.session();
			const name = try r.text();
			Result.ok({ kind: CommandKind.RenameSession, session: id, name: name })
		},
		CommandKind.SelectTab => {
			const id = try r.tab();
			Result.ok({ kind: CommandKind.SelectTab, tab: id })
		},
		CommandKind.NewTab => Result.ok({ kind: CommandKind.NewTab }),
		CommandKind.CloseTab => {
			const id = try r.tab();
			Result.ok({ kind: CommandKind.CloseTab, tab: id })
		},
		CommandKind.GotoTab => {
			const index = try r.i32();
			Result.ok({ kind: CommandKind.GotoTab, index: index })
		},
		CommandKind.CycleTab => {
			const by = try r.i32();
			Result.ok({ kind: CommandKind.CycleTab, by: by })
		},
		CommandKind.MoveTab => {
			const by = try r.i32();
			Result.ok({ kind: CommandKind.MoveTab, by: by })
		},
		CommandKind.RenameTab => {
			const id = try r.tab();
			const title = try r.optionalText();
			Result.ok({ kind: CommandKind.RenameTab, tab: id, title: title })
		},
		CommandKind.Split => {
			const id = try r.pane();
			const along = try r.axis();
			const before = splitsBefore(r.version) ? try r.flag() : false;
			Result.ok({
				kind: CommandKind.Split,
				pane: id,
				axis: along,
				before: before,
			});
		},
		CommandKind.ClosePane => {
			const id = try r.pane();
			Result.ok({ kind: CommandKind.ClosePane, pane: id })
		},
		CommandKind.SwapPanes => {
			if (!swapsPanes(r.version)) {
				return Result.err(ProtocolError.UnknownCommand);
			}
			const id = try r.pane();
			const active = try r.pane();
			Result.ok({ kind: CommandKind.SwapPanes, pane: id, active: active })
		},
		CommandKind.FocusPane => {
			const id = try r.pane();
			Result.ok({ kind: CommandKind.FocusPane, pane: id })
		},
		CommandKind.FocusDirection => {
			const d = try r.direction();
			const from = focusesFrom(r.version) ? try r.optionalPane() : null;
			Result.ok({ kind: CommandKind.FocusDirection, direction: d, from: from })
		},
		CommandKind.CyclePane => {
			const by = try r.i32();
			Result.ok({ kind: CommandKind.CyclePane, by: by })
		},
		CommandKind.Resize => {
			const d = try r.direction();
			const cells = try r.i32();
			Result.ok({ kind: CommandKind.Resize, direction: d, cells: cells })
		},
		CommandKind.MoveDivider => {
			const id = try r.pane();
			const along = try r.axis();
			const by = try r.i32();
			Result.ok({
				kind: CommandKind.MoveDivider,
				pane: id,
				axis: along,
				by: by,
			})
		},
		CommandKind.ToggleZoom => Result.ok({ kind: CommandKind.ToggleZoom }),
		CommandKind.Fit => Result.ok({ kind: CommandKind.Fit }),
	};
}

export function event(this r: Reader): Result<WorkspaceEvent, ProtocolError> {
	const kind = try memberOf(
		EVENT_KINDS,
		try r.u8(),
		ProtocolError.UnknownEvent,
	);
	return match (kind) {
		EventKind.PaneClosed => {
			const id = try r.pane();
			Result.ok({ kind: EventKind.PaneClosed, pane: id })
		},
		EventKind.TabsChanged => {
			const n = try r.count();
			const tabs: TabEntry[] = [];
			for (let i: int32 = 0; i < n; i++) {
				const id = try r.tab();
				const title = try r.optionalText();
				tabs.push({ id: id, title: title });
			}
			const active = try r.optionalTab();
			Result.ok({ kind: EventKind.TabsChanged, tabs: tabs, active: active })
		},
		EventKind.PaneOpened => {
			const id = try r.pane();
			const owner = try r.tab();
			const origin = try r.optionalPane();
			const placed = try r.rect();
			Result.ok({
				kind: EventKind.PaneOpened,
				pane: id,
				tab: owner,
				origin: origin,
				rect: placed,
			})
		},
		EventKind.PaneResized => {
			const id = try r.pane();
			const placed = try r.rect();
			Result.ok({ kind: EventKind.PaneResized, pane: id, rect: placed })
		},
		EventKind.ZoomChanged => {
			const owner = try r.tab();
			const id = try r.optionalPane();
			Result.ok({ kind: EventKind.ZoomChanged, tab: owner, pane: id })
		},
		EventKind.FocusChanged => {
			const id = try r.pane();
			Result.ok({ kind: EventKind.FocusChanged, pane: id })
		},
		EventKind.WorkspaceEmpty => Result.ok({ kind: EventKind.WorkspaceEmpty }),
	};
}
