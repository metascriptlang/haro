import { GraphicsOp } from "../../../../../neon/src/render/graphics";
import { TileCell } from "../../../../../void/src/void2d/node";
import {
	Color,
	Vec2,
	rgba,
	vec2,
	whiteTile,
} from "../../../../../void/src/void2d/types";
import { GLITCH_BANDS, GlitchFrame } from "../../../term/cursor";
import { Cell, outside } from "../../../term/cursorGeometry";
import { alpha } from "../../../term/dust";
import { resting, shownCorners } from "../../../term/trail";
import { CursorShape, Rgb } from "../../../vt/vt";
import { GLITCH_CYAN, GLITCH_RED } from "../../theme";
import { CURSOR_RADIUS } from "./cursorBlock";
import { CursorModel, cursorWidth, litShape } from "./cursorModel";

const PARTICLE_SIDE = 0.2;
const OUTLINE_PER_EM = 1.0 / 8;
const TRAIL_ALPHA = 0.6;
const GLITCH_SPLIT = 0.18;
const GLITCH_ALPHA = 0.75;

function colorOf(c: Rgb, alpha: float64): Color {
	const r = (c.r as float32) / 255;
	const g = (c.g as float32) / 255;
	const b = (c.b as float32) / 255;
	return rgba(r, g, b, alpha as float32);
}

function litCell(this c: CursorModel): Cell {
	const at = c.trail.destination;
	return {
		left: at.x as float32,
		top: at.y as float32,
		right: (at.x + c.cursorWidth()) as float32,
		bottom: (at.y + c.metrics.rowHeight()) as float32,
	};
}

function bandQuad(
	cell: Cell,
	top: float32,
	bottom: float32,
	dx: float32,
): Vec2[] {
	return [
		vec2(cell.left + dx, top),
		vec2(cell.right + dx, top),
		vec2(cell.right + dx, bottom),
		vec2(cell.left + dx, bottom),
	];
}

function filled(points: Vec2[], color: Color): GraphicsOp {
	return { kind: "fillConvex", points: points, color: color };
}

function glitchOps(this c: CursorModel, frame: GlitchFrame): GraphicsOp[] {
	const cell = c.litCell();
	const width = cell.right - cell.left;
	const band = (cell.bottom - cell.top) / (GLITCH_BANDS as float32);
	const split = width * (GLITCH_SPLIT as float32);
	const red = colorOf(GLITCH_RED, GLITCH_ALPHA);
	const cyan = colorOf(GLITCH_CYAN, GLITCH_ALPHA);
	let ops: GraphicsOp[] = [];
	for (let b: int32 = 0; b < GLITCH_BANDS; b++) {
		const top = cell.top + band * (b as float32);
		const shift = width * (frame.shifts[b] as float32);
		const left = bandQuad(cell, top, top + band, shift - split);
		const right = bandQuad(cell, top, top + band, shift + split);
		const leftPieces = frame.lit ? left.outside(cell) : [left];
		const rightPieces = frame.lit ? right.outside(cell) : [right];
		for (const piece of leftPieces) { ops.push(filled(piece, red)); }
		for (const piece of rightPieces) { ops.push(filled(piece, cyan)); }
	}
	return ops;
}

function shownQuad(this c: CursorModel): Vec2[] {
	let points: Vec2[] = [];
	for (const p of c.trail.shownCorners()) {
		points.push(vec2(p.x as float32, p.y as float32));
	}
	return points;
}

const ARC_STEPS: int32 = 4;

function toward(from: Vec2, to: Vec2, distance: float32): Vec2 {
	const dx = to.x - from.x;
	const dy = to.y - from.y;
	const length = Math.hypot(dx, dy) as float32;
	if (length == 0) { return from; }
	const part = Math.min(distance / length, 0.5) as float32;
	return vec2(from.x + dx * part, from.y + dy * part);
}

export function roundedCorners(quad: Vec2[], radius: float32): Vec2[] {
	let points: Vec2[] = [];
	const count = quad.length;
	for (let i = 0; i < count; i++) {
		const corner = quad[i];
		const start = toward(corner, quad[(i + count - 1) % count], radius);
		const end = toward(corner, quad[(i + 1) % count], radius);
		for (let k: int32 = 0; k <= ARC_STEPS; k++) {
			const t = (k as float32) / (ARC_STEPS as float32);
			const a = (1 - t) * (1 - t);
			const b = 2 * t * (1 - t);
			const c = t * t;
			points.push(vec2(
				a * start.x + b * corner.x + c * end.x,
				a * start.y + b * corner.y + c * end.y,
			));
		}
	}
	return points;
}

function roundedQuad(this c: CursorModel): Vec2[] {
	return roundedCorners(c.shownQuad(), CURSOR_RADIUS as float32);
}

function outlineOp(this c: CursorModel): GraphicsOp {
	return {
		kind: "strokePoly",
		points: c.roundedQuad(),
		width: (c.metrics.fontSize() * OUTLINE_PER_EM) as float32,
		closed: true,
		color: colorOf(c.tint, 1),
	};
}

function smearOps(this c: CursorModel): GraphicsOp[] {
	let ops: GraphicsOp[] = [];
	if (c.trail.resting()) { return ops; }
	const color = colorOf(c.tint, TRAIL_ALPHA);
	for (const piece of c.roundedQuad().outside(c.litCell())) {
		ops.push(filled(piece, color));
	}
	return ops;
}

export function operations(this c: CursorModel): GraphicsOp[] {
	const glitch = c.glitch;
	if (glitch !== null && c.at !== null && c.trail.resting()) {
		return c.glitchOps(glitch);
	}
	const shape = c.litShape();
	if (shape === null) { return []; }
	return match (shape) {
		CursorShape.BlockHollow => [c.outlineOp()],
		CursorShape.Bar | CursorShape.Underline =>
			[filled(c.shownQuad(), colorOf(c.tint, 1))],
		CursorShape.Block => c.smearOps(),
	};
}

export function dustCells(this c: CursorModel): TileCell[] {
	const side = c.metrics.cellWidth() * PARTICLE_SIDE;
	const tile = whiteTile(side as float32, side as float32);
	let cells: TileCell[] = [];
	for (const p of c.trail.dust.particles) {
		cells.push({
			x: (p.pos.x - side / 2) as float32,
			y: (p.pos.y - side / 2) as float32,
			tile: tile,
			color: colorOf(c.tint, p.alpha()),
			scaleX: 1,
			scaleY: 1,
			rotation: 0,
		});
	}
	return cells;
}
