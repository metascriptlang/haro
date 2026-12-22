import { CursorShape } from "../../../vt/vt";
import { animate, moveTo } from "../../../term/trail";
import { dustCells, operations } from "./cursorDrawing";
import { blockInk } from "./cursorModel";
import { cursorFor } from "./cursorRig";

test "a moving block lights its new cell at once and draws a fainter trail that leaves the lit cell uncovered" {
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
	for (const op of c.operations()) {
		if (op.kind == "fillConvex") {
			assert op.color.a < 1;
			for (const p of op.points) {
				assert p.x <= 154 || p.x >= 164 || p.y <= 44 || p.y >= 64;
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
