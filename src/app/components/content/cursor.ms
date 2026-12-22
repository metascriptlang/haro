import { NeonNode } from "../../../../../neon/src/render/node";
import {
	cancelFrame,
	frameNow,
	requestFrame,
} from "../../../../../neon/src/animation/frame";
import {
	Graphics,
	Scene2D,
	TileGroup,
} from "../../../../../neon/src/components/scene2d";
import { CursorEffects } from "../../../config/config";
import {
	BLINK_MS,
	blinks,
	glitchBurst,
	glitchRest,
	glitches,
	resets,
	shapeOf,
	slotAt,
} from "../../../term/cursor";
import { unit } from "../../../term/random";
import {
	animate,
	moveTo,
	rest,
	resting,
} from "../../../term/trail";
import { Cursor, CursorLook, CursorShape } from "../../../vt/vt";
import { dustCells, operations } from "./cursorDrawing";
import { CursorModel, blockInk, cursorWidth } from "./cursorModel";

function nextFrame(this c: CursorModel): int32 {
	return requestFrame((now: number): void => { c.step(now); });
}

function step(this c: CursorModel, now: number): void {
	const dt = Math.max(0, (now - c.last) / 1000);
	c.last = now;
	const shape = c.look.shapeOf(c.focused);
	const w = c.cursorWidth();
	const h = c.metrics.rowHeight();
	const animated = c.focused && shape == CursorShape.Block;
	const moving = animated
		? c.trail.animate(dt, shape, w, h)
		: c.trail.rest(shape, w, h);
	if (!c.trail.resting()) {
		c.holdBlink();
	} else if (c.blinkTimer === null) {
		c.syncBlink();
	}
	const glitching = c.playBurst(now);
	c.inkCell();
	const ops = c.operations();
	if (ops.length > 0 || c.drawing().length > 0) { c.setDrawing(ops); }
	const cells = c.dustCells();
	if (cells.length > 0 || c.dust().length > 0) { c.setDust(cells); }
	c.frame = moving || glitching ? c.nextFrame() : null;
}

function inkCell(this c: CursorModel): void {
	const ink = c.blockInk();
	if (ink != c.ink) {
		c.ink = ink;
		c.inked(ink);
	}
}

export function paintCursor(this c: CursorModel): void {
	if (c.closed) { return; }
	c.inkCell();
	const at = c.at;
	if (at !== null && c.look.visible) {
		c.hasVisiblePosition = true;
		c.trail.moveTo(
			c.left() + at.x * c.metrics.cellWidth(),
			c.top() + at.y * c.metrics.rowHeight(),
		);
	}
	if (c.frame !== null) { return; }
	c.last = frameNow();
	c.frame = c.nextFrame();
}

function stopBlink(this c: CursorModel): void {
	const timer = c.blinkTimer;
	if (timer !== null) { clearTimeout(timer); }
	c.blinkTimer = null;
	c.blinkOn = true;
	c.burst = [];
	c.glitch = null;
}

function holdBlink(this c: CursorModel): void {
	if (c.blinkTimer === null && c.blinkOn && c.burst.length == 0) { return; }
	c.stopBlink();
	c.inkCell();
}

function draw(this c: CursorModel): () => float64 {
	return (): float64 => c.trail.random.unit();
}

function startBurst(this c: CursorModel): void {
	c.burst = glitchBurst(c.draw());
	c.burstStart = frameNow();
	c.paintCursor();
}

function playBurst(this c: CursorModel, now: number): boolean {
	if (c.burst.length == 0) { return false; }
	const frame = c.burst.slotAt(now - c.burstStart);
	c.glitch = frame;
	if (frame === null) {
		c.burst = [];
		c.blinkOn = true;
		c.syncBlink();
		return false;
	}
	c.blinkOn = frame.lit;
	return true;
}

function armBlink(this c: CursorModel): void {
	if (c.closed) { return; }
	if (c.glitchOn && c.look.glitches(c.focused)) {
		c.blinkTimer = setTimeout((): void => {
			c.blinkTimer = null;
			c.startBurst();
		}, glitchRest(c.draw()));
		return;
	}
	c.blinkTimer = setTimeout((): void => {
		c.blinkTimer = null;
		c.blinkOn = !c.blinkOn;
		c.paintCursor();
		if (c.look.blinks(c.focused)) { c.armBlink(); }
	}, BLINK_MS);
}

function syncBlink(this c: CursorModel): void {
	if (!c.look.blinks(c.focused)) {
		c.stopBlink();
	} else if (c.blinkTimer === null && c.burst.length == 0) {
		c.armBlink();
	}
}

function restartBlink(this c: CursorModel): void {
	c.stopBlink();
	c.syncBlink();
	c.paintCursor();
}

export function showCursor(
	this c: CursorModel,
	at: Cursor | null,
	look: CursorLook,
): void {
	const unchanged = at == c.at && look == c.look && c.tint == c.shownTint;
	if (unchanged && c.frame === null && c.trail.resting()) { return; }
	c.shownTint = c.tint;
	if (at !== null) {
		c.setCol(at.x);
		c.setRow(at.y);
	} else {
		c.hasVisiblePosition = false;
	}
	c.at = at;
	c.look = look;
	c.syncBlink();
	c.paintCursor();
}

export function useEffects(this c: CursorModel, effects: CursorEffects): void {
	c.trail.smear = effects.trail;
	c.trail.dust.density = effects.dust;
	if (effects.glitch == c.glitchOn) { return; }
	c.glitchOn = effects.glitch;
	c.restartBlink();
}

let blurred: CursorModel | null = null;

function shown(this c: CursorModel): boolean {
	return c.at !== null && c.look.visible;
}

function arriveFrom(this c: CursorModel, other: CursorModel): void {
	if (!c.shown() || !c.trail.placed || !other.hasVisiblePosition) { return; }
	const own = c.trail.destination;
	const from = other.trail.destination;
	c.trail.moveTo(from.x, from.y);
	const _moving = c.trail.rest(
		c.look.shape,
		c.cursorWidth(),
		c.metrics.rowHeight(),
	);
	c.trail.moveTo(own.x, own.y);
}

export function focusCursor(this c: CursorModel, focused: boolean): void {
	const left = blurred;
	blurred = focused ? null : c;
	if (focused && left !== null && left !== c) { c.arriveFrom(left); }
	c.focused = focused;
	c.restartBlink();
}

export function closeCursor(this c: CursorModel): void {
	c.closed = true;
	c.stopBlink();
	const frame = c.frame;
	if (frame !== null) { cancelFrame(frame); }
	c.frame = null;
	if (blurred === c) { blurred = null; }
}

export function wakeCursor(this c: CursorModel, now: float64): void {
	if (!resets(c.lastReset, now)) { return; }
	c.lastReset = now;
	c.restartBlink();
}

export function CursorTrail(props: { model: CursorModel }): NeonNode {
	return <Scene2D>
		<Graphics operations={props.model.drawing()} />
		<TileGroup cells={props.model.dust()} />
	</Scene2D>;
}

when (testBuild) {
	import { GraphicsOp } from "../../../../../neon/src/render/graphics";
	import { TileCell } from "../../../../../void/src/void2d/node";
	import { CellInk } from "../../../grid/lines";
	import { shownCorners } from "../../../term/trail";
	import { CURSOR_TEXT } from "../../theme";
	import { RED, cursorFor } from "./cursorRig";

	interface InksSeen {
		count: int32;
		last: CellInk | null;
	}

	test "the cursor hands over its cell's ink while a focused block is drawn, and none otherwise" {
		const c = cursorFor({
			visible: true,
			shape: CursorShape.Block,
			blinking: true,
		});
		const seen: InksSeen = { count: 0, last: null };
		c.inked = (ink: CellInk | null): void => {
			seen.count += 1;
			seen.last = ink;
		};
		c.paintCursor();
		c.paintCursor();
		assert seen.count == 1;
		const lit: CellInk = { fg: CURSOR_TEXT, bg: RED };
		assert seen.last == lit;
		c.blinkOn = false;
		c.paintCursor();
		assert seen.count == 2 && seen.last === null;
		c.blinkOn = true;
		c.focused = false;
		c.paintCursor();
		assert seen.count == 2;
		c.focused = true;
		c.tint = { r: 0, g: 0, b: 255 };
		c.paintCursor();
		assert seen.count == 3;
		const last = seen.last;
		assert last !== null && last.bg == c.tint;
		c.look = { visible: true, shape: CursorShape.Underline, blinking: false };
		c.paintCursor();
		assert seen.count == 4 && seen.last === null;
	}

	test "a glitching block splits into red and cyan beside its lit cell, into bands of both while dark, and ends lit" {
		const c = cursorFor({
			visible: true,
			shape: CursorShape.Block,
			blinking: true,
		});
		c.trail.moveTo(34, 44);
		while (c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20)) {}
		c.burst = [
			{ lit: true, shifts: [0.3, 0, -0.3] },
			{ lit: false, shifts: [0, 0, 0] },
		];
		c.burstStart = 1000;
		assert c.playBurst(1000);
		assert c.blockInk() !== null;
		const fringes = c.operations();
		assert fringes.length == 6;
		for (const op of fringes) {
			if (op.kind == "fillConvex") {
				for (const p of op.points) { assert p.x <= 34 || p.x >= 44; }
			} else {
				assert false;
			}
		}
		assert c.playBurst(1030);
		assert c.blockInk() === null;
		assert c.operations().length == 6;
		assert !c.playBurst(1060);
		assert c.glitch === null && c.blinkOn && c.burst.length == 0;
		assert c.operations().length == 0;
		c.stopBlink();
	}

	function settle(this c: CursorModel): void {
		let now = c.last;
		while (c.frame !== null) {
			now += 16;
			c.step(now);
		}
	}

	test "showing a cursor that has not moved, changed look or tint arms no frame once it has settled" {
		const c = cursorFor({
			visible: true,
			shape: CursorShape.Bar,
			blinking: false,
		});
		const at: Cursor = { x: 3, y: 2, wide: false };
		const look: CursorLook = {
			visible: true,
			shape: CursorShape.Block,
			blinking: false,
		};
		c.showCursor(at, look);
		assert c.frame !== null;
		c.settle();
		c.showCursor(at, look);
		assert c.frame === null;
		c.showCursor({ x: 4, y: 2, wide: false }, look);
		assert c.frame !== null;
		c.settle();
		c.tint = { r: 0, g: 0, b: 255 };
		c.showCursor({ x: 4, y: 2, wide: false }, look);
		assert c.frame !== null;
	}

	test "a cursor that gains the focus travels there from the cursor that lost it, and stays put when the focus returns to it" {
		const look: CursorLook = {
			visible: true,
			shape: CursorShape.Block,
			blinking: false,
		};
		const a = cursorFor(look);
		const b = cursorFor(look);
		a.paintCursor();
		b.showCursor({ x: 33, y: 12, wide: false }, look);
		a.settle();
		b.settle();
		b.focusCursor(false);
		b.settle();
		a.focusCursor(false);
		a.focusCursor(true);
		assert a.trail.resting();
		a.focusCursor(false);
		b.focusCursor(true);
		assert !b.trail.resting();
		const first = b.trail.shownCorners()[0];
		assert first.x == 34 && first.y == 44;
		assert b.trail.destination.x == 334 && b.trail.destination.y == 244;
		b.settle();
		assert b.trail.resting();
		const landed = b.trail.shownCorners()[0];
		assert landed.x == 334 && landed.y == 244;
		a.settle();
		a.stopBlink();
		b.stopBlink();
	}

	test "a focus handoff starts at the previous cursor cell even while an editor hides it" {
		const look: CursorLook = {
			visible: true,
			shape: CursorShape.Block,
			blinking: false,
		};
		const a = cursorFor(look);
		const b = cursorFor(look);
		a.showCursor({ x: 5, y: 3, wide: false }, look);
		b.showCursor({ x: 33, y: 12, wide: false }, look);
		b.focusCursor(false);
		a.focusCursor(true);
		a.settle();
		b.settle();
		a.showCursor({ x: 6, y: 3, wide: false }, { ...look, visible: false });
		a.focusCursor(false);
		b.focusCursor(true);
		a.settle();
		assert a.operations().length == 0;
		const first = b.trail.shownCorners()[0];
		assert first.x == 54 && first.y == 64,
			"the trail did not start at the last visible cell";
		b.step(b.last + 16);
		assert b.operations().length > 0;
		b.settle();
		const arrived = b.trail.shownCorners()[0];
		assert arrived.x == 334 && arrived.y == 244;
	}

	test "focus does not animate from a cursor that left the viewport and returned hidden" {
		const look: CursorLook = {
			visible: true,
			shape: CursorShape.Block,
			blinking: false,
		};
		const hidden: CursorLook = { ...look, visible: false };
		const a = cursorFor(look);
		const b = cursorFor(look);
		a.paintCursor();
		b.showCursor({ x: 33, y: 12, wide: false }, look);
		a.settle();
		b.settle();
		a.showCursor(null, hidden);
		a.showCursor({ x: 3, y: 2, wide: false }, hidden);
		a.focusCursor(false);
		b.focusCursor(true);
		assert b.trail.resting();
		a.settle();
		b.settle();
	}

	test "a step at rest leaves the drawing and the dust alone, and clears them once when they empty" {
		const c = cursorFor({
			visible: true,
			shape: CursorShape.Block,
			blinking: false,
		});
		c.trail.moveTo(34, 44);
		while (c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20)) {}
		const sets = { drawing: 0, dust: 0 };
		const setDrawing = c.setDrawing;
		const setDust = c.setDust;
		c.setDrawing = (
			v: GraphicsOp[] | ((prev: GraphicsOp[]) => GraphicsOp[]),
		): void => {
			sets.drawing += 1;
			setDrawing(v);
		};
		c.setDust = (v: TileCell[] | ((prev: TileCell[]) => TileCell[])): void => {
			sets.dust += 1;
			setDust(v);
		};
		c.step(100);
		assert sets.drawing == 0 && sets.dust == 0;
	}

	test "a blinking cursor stays drawn while it moves and blinks again from on once it rests" {
		const c = cursorFor({
			visible: true,
			shape: CursorShape.Block,
			blinking: true,
		});
		c.trail.moveTo(34, 44);
		while (c.trail.animate(1.0 / 60, CursorShape.Block, 10, 20)) {}
		c.trail.moveTo(134, 44);
		c.blinkOn = false;
		c.step(16);
		assert c.blinkOn;
		assert c.operations().length == 1;
		c.settle();
		assert c.trail.resting();
		assert c.blinkOn;
		assert c.blinkTimer !== null;
		c.stopBlink();
	}

	test "a bar or underline cursor lands on its new cell in the step it moves, with no trail and no dust" {
		for (const shape of [CursorShape.Bar, CursorShape.Underline]) {
			const c = cursorFor({ visible: true, shape: shape, blinking: false });
			c.trail.moveTo(34, 44);
			c.step(0);
			c.trail.moveTo(234, 84);
			c.step(16);
			assert c.trail.resting(), `${shape}`;
			assert c.trail.dust.particles.length == 0, `${shape}`;
			assert c.frame === null, `${shape}`;
			const at = c.trail.shownCorners();
			assert at[0].x >= 234 && at[2].x <= 244, `${shape}`;
			assert at[0].y >= 84 && at[2].y <= 104, `${shape}`;
			c.look = { visible: true, shape: CursorShape.Block, blinking: false };
			c.trail.moveTo(34, 44);
			c.step(32);
			assert !c.trail.resting(), `${shape}: a block still glides`;
			c.closeCursor();
		}
	}

	test "a closed cursor's blink timer is cleared and no later blink or frame is armed" {
		const c = cursorFor({
			visible: true,
			shape: CursorShape.Block,
			blinking: true,
		});
		c.syncBlink();
		assert c.blinkTimer !== null;
		c.paintCursor();
		assert c.frame !== null;
		c.focusCursor(false);
		assert blurred === c;
		c.closeCursor();
		assert c.blinkTimer === null;
		assert c.frame === null;
		c.syncBlink();
		c.paintCursor();
		assert c.blinkTimer === null;
		assert c.frame === null;
		assert blurred === null;
	}
}
