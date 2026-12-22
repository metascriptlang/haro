import { CursorShape } from "../vt/vt";
import {
	ANIMATION_LENGTH,
	Corner,
	SHORT_ANIMATION_LENGTH,
	alignment,
	corner,
	follow,
	hopsShort,
	jump,
	relativeFor,
	resting,
	snap,
} from "./corner";
import {
	Dust,
	PARTICLE_LIFETIME,
	PARTICLE_OPACITY,
	PARTICLE_SPEED,
	alpha,
	clear,
	empty,
	spray,
} from "./dust";
import {
	Head,
	JUMP,
	TYPING,
	advance,
	drawn,
	landing,
	place,
	restingOn,
	start,
	windUp,
} from "./head";
import { Random, seeded } from "./random";
import { Point, length, middle, minus, plus, point, times } from "./vector";

export interface Trail {
	corners: Corner[];
	head: Head;
	dust: Dust;
	random: Random;
	destination: Point;
	travel: Point;
	shape: Point;
	jumped: boolean;
	placed: boolean;
	typing: boolean;
	smear: boolean;
}

export function start(this typeof Trail): Trail {
	return {
		corners: [
			corner(-0.5, -0.5),
			corner(0.5, -0.5),
			corner(0.5, 0.5),
			corner(-0.5, 0.5),
		],
		head: Head.start(),
		dust: Dust.empty(),
		random: Random.seeded(),
		destination: point(0, 0),
		travel: point(0, 0),
		shape: point(0, 0),
		jumped: false,
		placed: false,
		typing: false,
		smear: true,
	};
}

export function moveTo(this t: Trail, x: float64, y: float64): void {
	t.jumped = t.jumped ||
		Math.abs(x - t.destination.x) > 0.01 ||
		Math.abs(y - t.destination.y) > 0.01;
	t.destination = point(x, y);
}

function reshape(this t: Trail, shape: CursorShape): void {
	const probe = point(0.5, -0.5).relativeFor(shape);
	if (probe == t.shape) { return; }
	t.shape = probe;
	for (const c of t.corners) { c.relative = c.standard.relativeFor(shape); }
	t.dust.remainder = 0;
}

function currents(this t: Trail): Point[] {
	let points: Point[] = [];
	for (const c of t.corners) { points.push(c.current); }
	return points;
}

function land(this t: Trail, center: Point, cell: Point): void {
	t.head.place(t.destination);
	t.placed = true;
	for (const c of t.corners) { c.snap(center, cell); }
}

function stretch(this t: Trail, center: Point, cell: Point): void {
	const aligned: float64[] = [];
	let lo = Infinity;
	let hi = -Infinity;
	for (const c of t.corners) {
		const a = c.alignment(center, cell);
		aligned.push(a);
		if (a < lo) { lo = a; }
		if (a > hi) { hi = a; }
	}
	for (let i = 0; i < t.corners.length; i++) {
		const a = (aligned[i] - lo) / (hi - lo);
		const along = Number.isFinite(a) ? Math.min(1, Math.max(0, a)) : 1;
		t.corners[i].jump(center, cell, along);
	}
}

function launch(this t: Trail, center: Point, cell: Point): void {
	t.typing = t.corners[0].hopsShort(center, cell);
	t.travel = t.destination.minus(t.head.at);
	if (!t.placed) {
		t.head.place(t.destination);
	} else if (t.head.restingOn(t.destination)) {
		t.head.windUp(t.destination, cell);
	}
	t.placed = true;
	t.stretch(center, cell);
}

function ride(this t: Trail, half: Point, cell: Point, dt: float64): boolean {
	t.head.advance(t.destination, cell, t.typing ? TYPING : JUMP, dt);
	const at = t.typing
		? t.head.drawn()
		: t.head.landing(t.destination, t.travel);
	const center = at.plus(half);
	let moving = !t.head.restingOn(t.destination);
	for (const c of t.corners) {
		if (c.follow(center, cell, dt)) { moving = true; }
	}
	return moving;
}

export function animate(
	this t: Trail,
	dt: float64,
	shape: CursorShape,
	w: float64,
	h: float64,
): boolean {
	t.reshape(shape);
	const cell = point(w, h);
	const half = cell.times(0.5);
	const center = t.destination.plus(half);
	const jumped = t.jumped;
	t.jumped = false;
	if (center == point(0, 0)) { return false; }
	if (jumped && t.smear) {
		t.launch(center, cell);
	} else if (jumped) {
		t.land(center, cell);
	}
	const moving = t.ride(half, cell, dt);
	return t.dust.spray(t.random, t.currents().middle(), h, dt) || moving;
}

export function rest(
	this t: Trail,
	shape: CursorShape,
	w: float64,
	h: float64,
): boolean {
	t.reshape(shape);
	const cell = point(w, h);
	t.jumped = false;
	t.land(t.destination.plus(cell.times(0.5)), cell);
	t.dust.clear(t.currents().middle());
	return false;
}

export function resting(this t: Trail): boolean {
	if (!t.head.restingOn(t.destination)) { return false; }
	for (const c of t.corners) {
		if (!c.resting()) { return false; }
	}
	return true;
}

export function shownCorners(this t: Trail): Point[] {
	const fx = t.destination.x - Math.trunc(t.destination.x);
	const fy = t.destination.y - Math.trunc(t.destination.y);
	let shown: Point[] = [];
	for (const c of t.currents()) {
		shown.push(point(Math.round(c.x - fx) + fx, Math.round(c.y - fy) + fy));
	}
	return shown;
}

const FRAME: float64 = 1.0 / 60;

function settled(
	this t: Trail,
	shape: CursorShape,
	w: float64,
	h: float64,
): int32 {
	let frames = 0;
	while (t.animate(FRAME, shape, w, h)) { frames += 1; }
	return frames;
}

function placed(x: float64, y: float64): Trail {
	const t = Trail.start();
	t.moveTo(x, y);
	const _frames = t.settled(CursorShape.Block, 10, 20);
	return t;
}

function near(a: float64, b: float64): boolean {
	return Math.abs(a - b) < 0.001;
}

function convex(this q: Point[]): boolean {
	let sign = 0.0;
	for (let i = 0; i < q.length; i++) {
		const a = q[i];
		const b = q[(i + 1) % q.length];
		const c = q[(i + 2) % q.length];
		const turn = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
		if (turn == 0) { continue; }
		if (sign != 0 && (turn > 0) != (sign > 0)) { return false; }
		sign = turn;
	}
	return true;
}

test "the cursor rests with its corners on the cell it was moved to" {
	const t = placed(30, 40);
	const shown = t.shownCorners();
	assert shown[0] == point(30, 40);
	assert shown[2] == point(40, 60);
}

test "an unfocused cursor rests at once on its cell, drops its particles and asks for no frame" {
	const t = placed(30, 40);
	t.moveTo(130, 140);
	assert t.animate(FRAME, CursorShape.Block, 10, 20);
	assert !t.rest(CursorShape.Block, 10, 20);
	assert t.resting();
	assert t.dust.particles.length == 0;
	assert t.shownCorners()[0] == point(130, 140);
	assert !t.animate(FRAME, CursorShape.Block, 10, 20);
}

test "a long jump without dust stops asking for frames within half a pixel and still shows the cursor on its cell" {
	const t = placed(30, 40);
	t.dust.density = 0;
	t.moveTo(1030, 640);
	const frames = t.settled(CursorShape.Block, 10, 20);
	assert frames > 0 && frames <= 28;
	assert t.shownCorners()[0] == point(1030, 640);
	assert t.shownCorners()[2] == point(1040, 660);
}

test "a typed character bounces the whole cursor past the new cell and back onto it" {
	const t = placed(30, 40);
	t.moveTo(40, 40);
	let frames = 0;
	let farthest: float64 = 30;
	while (!t.resting() || frames == 0) {
		const _moving = t.animate(FRAME, CursorShape.Block, 10, 20);
		const at = t.currents();
		assert near(at[1].x - at[0].x, 10);
		farthest = Math.max(farthest, at[0].x);
		frames += 1;
	}
	assert farthest > 42 && farthest < 46;
	assert t.shownCorners()[0] == point(40, 40);
	assert frames > 4 && frames < 20;
	for (const c of t.corners) {
		assert near(c.length, SHORT_ANIMATION_LENGTH);
	}
}

test "a jump along the pixel diagonal moves its side corners at half the trailing pace" {
	const t = placed(30, 40);
	t.moveTo(130, 140);
	assert t.animate(FRAME, CursorShape.Block, 10, 20);
	assert near(t.corners[2].length, 0);
	assert near(t.corners[0].length, ANIMATION_LENGTH);
	assert near(t.corners[1].length, ANIMATION_LENGTH / 2);
	assert near(t.corners[3].length, ANIMATION_LENGTH / 2);
}

test "every jump keeps the cursor's shape convex until it rests" {
	const targets = [
		point(130, 40),
		point(830, 40),
		point(130, 840),
		point(-270, -360),
		point(40, 40),
	];
	for (const to of targets) {
		const t = placed(30, 40);
		t.moveTo(to.x, to.y);
		let frames = 0;
		while (!t.resting() || frames == 0) {
			const _moving = t.animate(FRAME, CursorShape.Block, 10, 20);
			assert t.shownCorners().convex();
			frames += 1;
		}
	}
}

test "sixty and a hundred and twenty frames a second move the head alike and the tail within a cell" {
	const a = placed(30, 40);
	const b = placed(30, 40);
	a.moveTo(130, 240);
	b.moveTo(130, 240);
	for (let f = 0; f < 60; f++) {
		const _a = a.animate(FRAME, CursorShape.Block, 10, 20);
		const _b = b.animate(FRAME / 2, CursorShape.Block, 10, 20);
		const _c = b.animate(FRAME / 2, CursorShape.Block, 10, 20);
		assert a.head.drawn().minus(b.head.drawn()).length() < 0.000001;
		const ca = a.currents();
		const cb = b.currents();
		for (let i = 0; i < 4; i++) {
			assert ca[i].minus(cb[i]).length() < 10;
		}
	}
	assert a.resting() && b.resting();
}

test "a bar keeps its corners in the left eighth of the cell" {
	const t = placed(30, 40);
	const _moving = t.animate(FRAME, CursorShape.Bar, 10, 20);
	const _frames = t.settled(CursorShape.Bar, 10, 20);
	assert near(t.corners[1].current.x, 31.25);
	assert near(t.corners[2].current.y, 60);
}

test "dust leaves from under the row the cursor travels and falls there instead of riding along with it" {
	const t = placed(30, 40);
	t.moveTo(130, 40);
	for (let f = 0; f < 4; f++) {
		const _moving = t.animate(FRAME, CursorShape.Block, 10, 20);
	}
	assert t.dust.particles.length > 0;
	let before: Point[] = [];
	for (const p of t.dust.particles) {
		assert p.pos.y >= 60;
		assert p.speed.y > 0;
		before.push(p.pos);
	}
	t.dust.density = 0;
	const _next = t.animate(FRAME, CursorShape.Block, 10, 20);
	for (const p of t.dust.particles) {
		let nearest = Infinity;
		for (const b of before) {
			nearest = Math.min(nearest, p.pos.minus(b).length());
		}
		assert nearest <= 3 * PARTICLE_SPEED * 1.5 * FRAME;
	}
}

test "the corners rest on their cell before the dust of the move has faded" {
	const t = placed(30, 40);
	assert t.resting();
	t.moveTo(30, 240);
	assert t.animate(FRAME, CursorShape.Block, 10, 20);
	assert !t.resting();
	let frames = 0;
	while (!t.resting()) {
		assert t.animate(FRAME, CursorShape.Block, 10, 20);
		frames += 1;
	}
	assert frames < 60;
	assert t.dust.particles.length > 0;
	for (const p of t.dust.particles) {
		assert p.lifetime <= PARTICLE_LIFETIME;
		assert p.alpha() <= PARTICLE_OPACITY;
	}
	const faded = t.settled(CursorShape.Block, 10, 20);
	assert t.dust.particles.length == 0;
	assert faded <= ((PARTICLE_LIFETIME / FRAME) as int32) + 1;
}

test "a long jump stretches from the old cell to the new one at once, then its head springs past the new cell and back" {
	const t = placed(30, 40);
	t.moveTo(150, 40);
	const _first = t.animate(FRAME, CursorShape.Block, 10, 20);
	assert near(t.corners[1].length, 0) && near(t.corners[2].length, 0);
	assert near(t.corners[0].length, ANIMATION_LENGTH);
	assert t.currents()[1] == point(160, 40);
	assert t.currents()[0].x < 70;
	let farthest = 0.0;
	let frames = 0;
	while (!t.resting()) {
		const _moving = t.animate(FRAME, CursorShape.Block, 10, 20);
		const q = t.currents();
		farthest = Math.max(farthest, q[1].x);
		assert q[0].x <= q[1].x;
		frames += 1;
	}
	assert farthest > 160;
	assert frames < 90;
	assert t.shownCorners()[1] == point(160, 40);
}

test "a trail with its smear off lands on the new cell in the frame it moves" {
	const t = placed(30, 40);
	t.smear = false;
	t.moveTo(130, 80);
	const _moving = t.animate(FRAME, CursorShape.Block, 10, 20);
	assert t.resting();
	const shown = t.shownCorners();
	assert shown[0] == point(130, 80);
	assert shown[2] == point(140, 100);
}

test "a trail with no dust leaves none behind a long move" {
	const t = placed(30, 40);
	t.dust.density = 0;
	t.moveTo(330, 240);
	for (let f = 0; f < 30; f++) {
		const _moving = t.animate(FRAME, CursorShape.Block, 10, 20);
	}
	assert t.dust.particles.length == 0;
}
