import { Vec2, vec2 } from "../../../../../void/src/void2d/types";
import { CursorShape } from "../../../vt/vt";
import { animate, moveTo, shownCorners } from "../../../term/trail";
import { Point } from "../../../term/vector";
import { dustCells, operations, roundedCorners } from "./cursorDrawing";
import { blockInk } from "./cursorModel";
import { cursorFor } from "./cursorRig";

test "a moving block lights its new cell at once and draws a fainter trail with cut corners that leaves the lit cell uncovered" {
	const c = cursorFor({
		visible: true,
		shape: CursorShape.Block,
		blinking: false,
	});
	c.trail.moveTo(34, 44);
	while (c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20)) {}
	assert c.operations().length == 0;
	assert c.blockInk() !== null;
	c.trail.moveTo(154, 44);
	assert c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20);
	assert c.blockInk() !== null;
	assert c.operations().length > 0;
	const corners = c.trail.shownCorners();
	for (const op of c.operations()) {
		if (op.kind == "fillConvex") {
			assert op.color.a < 1;
			for (const p of op.points) {
				assert p.x <= 154 || p.x >= 164 || p.y <= 44 || p.y >= 64;
				assert !corners.some((q: Point): boolean => q.x == p.x && q.y == p.y);
			}
		} else {
			assert false;
		}
	}
	c.look = { visible: true, shape: CursorShape.Bar, blinking: false };
	assert c.operations().length == 1;
}

test "an unfocused cursor is an outline an eighth of an em wide, and a hidden one draws nothing" {
	const c = cursorFor({
		visible: true,
		shape: CursorShape.Bar,
		blinking: false,
	});
	c.focused = false;
	const outline = c.operations()[0];
	if (outline.kind == "strokePoly") {
		assert outline.width == 2;
		assert outline.closed;
	} else {
		assert false;
	}
	c.look = { visible: false, shape: CursorShape.Bar, blinking: false };
	assert c.operations().length == 0;
}

test "an outline's corners are cut to the radius and its sides stay on the cell's edges" {
	const cell = [vec2(0, 0), vec2(10, 0), vec2(10, 20), vec2(0, 20)];
	const points = roundedCorners(cell, 2);
	assert cell.every((corner: Vec2): boolean => !points.includes(corner));
	for (const onEdge of [vec2(2, 0), vec2(8, 0), vec2(10, 2), vec2(0, 18)]) {
		assert points.includes(onEdge), `${onEdge.x},${onEdge.y}`;
	}
	assert points.every((p: Vec2): boolean =>
		p.x >= 0 && p.x <= 10 && p.y >= 0 && p.y <= 20);
}

test "each particle is a square a fifth of a cell wide that fades with its lifetime" {
	const c = cursorFor({
		visible: false,
		shape: CursorShape.Block,
		blinking: false,
	});
	c.trail.moveTo(34, 44);
	while (c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20)) {}
	c.trail.moveTo(34, 244);
	while (c.trail.dust.particles.length == 0) {
		const _moving = c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20);
	}
	const cells = c.dustCells();
	assert cells.length == c.trail.dust.particles.length;
	assert cells.length > 0;
	assert cells[0].tile.w == 2;
	assert cells[0].color.a <= 1;
}
