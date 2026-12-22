import { Axis, CellRect, DividerCells, Pane, PaneId, Placed } from "./tree";

export enum Direction {
	Left,
	Right,
	Up,
	Down,
}

export function axisOf(d: Direction): Axis {
	return match (d) {
		Direction.Left | Direction.Right => Axis.SideBySide,
		Direction.Up | Direction.Down => Axis.Stacked,
	};
}

export function rectOf(placed: Placed[], id: PaneId): CellRect | null {
	for (const p of placed) {
		if (p.pane.id == id) { return p.rect; }
	}
	return null;
}

function center2(r: CellRect): [int32, int32] {
	return [2 * r.x + r.cols, 2 * r.y + r.rows];
}

export function nearest(placed: Placed[], from: CellRect): Pane {
	const [cx, cy] = center2(from);
	let best = placed[0];
	let bestDistance: int64 = -1;
	for (const p of placed) {
		const [x, y] = center2(p.rect);
		const dx = (x - cx) as int64;
		const dy = (y - cy) as int64;
		const distance = dx * dx + dy * dy;
		if (
			bestDistance < 0 ||
			distance < bestDistance ||
			(distance == bestDistance && p.pane.focusedAt > best.pane.focusedAt)
		) {
			best = p;
			bestDistance = distance;
		}
	}
	return best.pane;
}

function touches(
	from: CellRect,
	to: CellRect,
	d: Direction,
	gap: DividerCells,
): boolean {
	return match (d) {
		Direction.Left => to.x + to.cols + gap.cols == from.x,
		Direction.Right => from.x + from.cols + gap.cols == to.x,
		Direction.Up => to.y + to.rows + gap.rows == from.y,
		Direction.Down => from.y + from.rows + gap.rows == to.y,
	};
}

function overlap(from: CellRect, to: CellRect, d: Direction): int32 {
	return match (axisOf(d)) {
		Axis.SideBySide => Math.min(from.y + from.rows, to.y + to.rows) -
			Math.max(from.y, to.y),
		Axis.Stacked => Math.min(from.x + from.cols, to.x + to.cols) -
			Math.max(from.x, to.x),
	};
}

function neighbour(
	placed: Placed[],
	from: CellRect,
	d: Direction,
	gap: DividerCells,
): Pane | null {
	let best: Pane | null = null;
	let bestOverlap: int32 = 0;
	for (const p of placed) {
		if (!touches(from, p.rect, d, gap)) { continue; }
		const shared = overlap(from, p.rect, d);
		if (shared <= 0) { continue; }
		if (
			best === null ||
			shared > bestOverlap ||
			(shared == bestOverlap && p.pane.focusedAt > best.focusedAt)
		) {
			best = p.pane;
			bestOverlap = shared;
		}
	}
	return best;
}

function reach(r: CellRect, d: Direction): int32 {
	return match (d) {
		Direction.Left => r.x,
		Direction.Right => -r.x,
		Direction.Up => r.y,
		Direction.Down => -r.y,
	};
}

// Past the edge a move wraps to the farthest pane on the other side that
// shares the row (left, right) or column (up, down). A pane alone along that
// axis has nowhere to go, so the key stays with its program.
function wrapTarget(
	placed: Placed[],
	id: PaneId,
	from: CellRect,
	d: Direction,
): Pane | null {
	let best: Pane | null = null;
	let bestReach: int32 = 0;
	let bestOverlap: int32 = 0;
	for (const p of placed) {
		const shared = overlap(from, p.rect, d);
		if (p.pane.id == id || shared <= 0) { continue; }
		const far = reach(p.rect, d);
		if (
			best === null ||
			far > bestReach ||
			(far == bestReach && shared > bestOverlap) ||
			(far == bestReach &&
				shared == bestOverlap &&
				p.pane.focusedAt > best.focusedAt)
		) {
			best = p.pane;
			bestReach = far;
			bestOverlap = shared;
		}
	}
	return best;
}

export function toward(
	placed: Placed[],
	id: PaneId,
	d: Direction,
	gap: DividerCells,
): Pane | null {
	const from = rectOf(placed, id);
	if (from === null) { return null; }
	return neighbour(placed, from, d, gap) ?? wrapTarget(placed, id, from, d);
}
