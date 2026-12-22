import {
	Point,
	dot,
	inCells,
	inPixels,
	length,
	minus,
	plus,
	point,
	times,
} from "./vector";

const TICK: float64 = 0.017;
const ANTICIPATION: float64 = 0.2;
const MAX_WINDUP: float64 = 2;
const STOP_DISTANCE: float64 = 0.1;
const MAX_TICKS_PER_FRAME: int32 = 30;

export struct Feel {
	stiffness: float64;
	damping: float64;
}

export const JUMP: Feel = { stiffness: 0.3, damping: 0.5 };
export const TYPING: Feel = { stiffness: 0.6, damping: 0.25 };

export interface Head {
	at: Point;
	from: Point;
	velocity: Point;
	lag: float64;
}

export function start(this typeof Head): Head {
	return { at: point(0, 0), from: point(0, 0), velocity: point(0, 0), lag: 0 };
}

export function place(this h: Head, to: Point): void {
	h.at = to;
	h.from = to;
	h.velocity = point(0, 0);
	h.lag = 0;
}

export function restingOn(this h: Head, to: Point): boolean {
	return h.at == to && h.from == to && h.velocity == point(0, 0);
}

export function windUp(this h: Head, to: Point, cell: Point): void {
	const back = h.at.minus(to).times(ANTICIPATION).inCells(cell);
	const cells = back.length();
	const capped = cells > MAX_WINDUP ? back.times(MAX_WINDUP / cells) : back;
	h.velocity = capped.inPixels(cell);
}

function tick(this h: Head, to: Point, cell: Point, feel: Feel): boolean {
	const keep = 1 - feel.damping;
	const pull = feel.stiffness / (1 + 2.5 * keep);
	h.from = h.at;
	h.velocity = h.velocity.plus(to.minus(h.at).times(pull));
	h.at = h.at.plus(h.velocity);
	h.velocity = h.velocity.times(keep);
	const far = to.minus(h.at).inCells(cell).length();
	const fast = h.velocity.inCells(cell).length();
	if (far > STOP_DISTANCE || fast > STOP_DISTANCE) { return true; }
	h.place(to);
	return false;
}

export function advance(
	this h: Head,
	to: Point,
	cell: Point,
	feel: Feel,
	dt: float64,
): void {
	if (h.restingOn(to)) { return; }
	h.lag += dt;
	let ticks = 0;
	while (h.lag >= TICK) {
		if (ticks == MAX_TICKS_PER_FRAME) {
			h.lag = 0;
			break;
		}
		h.lag -= TICK;
		ticks += 1;
		if (!h.tick(to, cell, feel)) { return; }
	}
}

export function drawn(this h: Head): Point {
	return h.from.plus(h.at.minus(h.from).times(h.lag / TICK));
}

export function landing(this h: Head, to: Point, travel: Point): Point {
	const head = h.drawn();
	return head.minus(to).dot(travel) > 0 ? head : to;
}
