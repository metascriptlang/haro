import { CursorShape } from "../vt/vt";
import {
	Point,
	dot,
	inCells,
	minus,
	normalized,
	point,
} from "./vector";

export const ANIMATION_LENGTH: float64 = 0.15;
export const SHORT_ANIMATION_LENGTH: float64 = 0.04;
const TRAIL_SIZE: float64 = 1.0;
const BAR_FRACTION: float64 = 1.0 / 8;
const REST_PIXELS: float64 = 0.5;

struct Spring {
	position: float64;
	velocity: float64;
}

const AT_REST: Spring = { position: 0, velocity: 0 };

export interface Corner {
	standard: Point;
	relative: Point;
	current: Point;
	previous: Point;
	x: Spring;
	y: Spring;
	length: float64;
}

function settle(this s: Spring, dt: float64, span: float64): Spring {
	if (span <= dt) { return AT_REST; }
	if (s.position == 0) { return s; }
	const omega = 4 / span;
	const a = s.position;
	const b = s.position * omega + s.velocity;
	const c = Math.exp(-omega * dt);
	const position = (a + b * dt) * c;
	if (Math.abs(position) < REST_PIXELS) { return AT_REST; }
	return {
		position: position,
		velocity: c * (-a * omega - b * dt * omega + b),
	};
}

function lerp(from: float64, to: float64, t: float64): float64 {
	return from + (to - from) * t;
}

export function corner(x: float64, y: float64): Corner {
	return {
		standard: point(x, y),
		relative: point(x, y),
		current: point(0, 0),
		previous: point(-1000, -1000),
		x: AT_REST,
		y: AT_REST,
		length: 0,
	};
}

export function relativeFor(this standard: Point, shape: CursorShape): Point {
	return match (shape) {
		CursorShape.Bar =>
			point((standard.x + 0.5) * BAR_FRACTION - 0.5, standard.y),
		CursorShape.Underline =>
			point(standard.x, -((-standard.y + 0.5) * BAR_FRACTION - 0.5)),
		CursorShape.Block | CursorShape.BlockHollow => standard,
	};
}

function target(this c: Corner, center: Point, cell: Point): Point {
	return point(
		center.x + c.relative.x * cell.x,
		center.y + c.relative.y * cell.y,
	);
}

export function resting(this c: Corner): boolean {
	return c.x.position == 0 && c.y.position == 0;
}

export function alignment(this c: Corner, center: Point, cell: Point): float64 {
	const travel = c.target(center, cell).minus(c.previous).normalized();
	return travel.dot(c.relative.normalized());
}

export function hopsShort(this c: Corner, center: Point, cell: Point): boolean {
	const hop = c.target(center, cell).minus(c.previous).inCells(cell);
	return Math.abs(hop.x) <= 2.001 && Math.abs(hop.y) <= 0.001;
}

export function snap(this c: Corner, center: Point, cell: Point): void {
	const to = c.target(center, cell);
	c.current = to;
	c.previous = to;
	c.x = AT_REST;
	c.y = AT_REST;
}

export function jump(
	this c: Corner,
	center: Point,
	cell: Point,
	aligned: float64,
): void {
	if (c.hopsShort(center, cell)) {
		c.length = Math.min(ANIMATION_LENGTH, SHORT_ANIMATION_LENGTH);
		return;
	}
	const leading = ANIMATION_LENGTH *
		Math.min(1, Math.max(0, 1 - TRAIL_SIZE));
	c.length = lerp(ANIMATION_LENGTH, leading, aligned);
}

export function follow(
	this c: Corner,
	center: Point,
	cell: Point,
	dt: float64,
): boolean {
	const to = c.target(center, cell);
	if (to != c.previous) {
		c.x = { position: to.x - c.current.x, velocity: c.x.velocity };
		c.y = { position: to.y - c.current.y, velocity: c.y.velocity };
		c.previous = to;
	}
	c.x = c.x.settle(dt, c.length);
	c.y = c.y.settle(dt, c.length);
	c.current = point(to.x - c.x.position, to.y - c.y.position);
	return !c.resting();
}

const FRAME: float64 = 1.0 / 60;

test "a critically damped spring closes on its target without overshooting and rests at zero" {
	let s: Spring = { position: 100, velocity: 0 };
	let steps = 0;
	while (s.position != 0) {
		s = s.settle(FRAME, ANIMATION_LENGTH);
		assert s.position >= 0;
		steps += 1;
	}
	assert s == AT_REST;
	assert steps < 60;
}

test "a spring whose animation is shorter than the frame snaps to its target" {
	const wound: Spring = { position: 100, velocity: 5 };
	assert wound.settle(FRAME, FRAME) == AT_REST;
}
