import { Random, unit } from "./random";
import {
	Point,
	length,
	minus,
	normalized,
	plus,
	point,
	rotated,
	times,
} from "./vector";

export const PARTICLE_DENSITY: float64 = 4.0;
export const PARTICLE_OPACITY: float64 = 200.0 / 255;
export const PARTICLE_LIFETIME: float64 = 0.5;
export const PARTICLE_SPEED: float64 = 10.0;
const PARTICLE_CURL: float64 = 1.0;

export struct Particle {
	pos: Point;
	speed: Point;
	rotation: float64;
	lifetime: float64;
}

export interface Dust {
	particles: Particle[];
	density: float64;
	spawnedFrom: Point;
	remainder: float64;
}

export function empty(this typeof Dust): Dust {
	return {
		particles: [],
		density: PARTICLE_DENSITY,
		spawnedFrom: point(0, 0),
		remainder: 0,
	};
}

export function clear(this d: Dust, at: Point): void {
	d.particles = [];
	d.spawnedFrom = at;
}

function age(this d: Dust, dt: float64): void {
	let i = 0;
	while (i < d.particles.length) {
		const p = d.particles[i];
		if (p.lifetime - dt <= 0) {
			d.particles[i] = d.particles[d.particles.length - 1];
			const _dead = d.particles.pop();
			continue;
		}
		d.particles[i] = {
			pos: p.pos.plus(p.speed.times(dt)),
			speed: p.speed.rotated(dt * p.rotation),
			rotation: p.rotation,
			lifetime: p.lifetime - dt,
		};
		i += 1;
	}
}

function direction(random: Random): Point {
	const x = random.unit();
	const y = random.unit();
	return point(x * 2 - 1, y * 2 - 1).normalized();
}

function spawn(
	this d: Dust,
	random: Random,
	center: Point,
	rowHeight: float64,
): void {
	const from = d.spawnedFrom;
	const travel = center.minus(from);
	const wanted = (travel.length() / rowHeight) * d.density + d.remainder;
	const count = Math.floor(wanted) as int32;
	d.remainder = wanted - (count as float64);
	for (let n = 0; n < count; n++) {
		const share = ((n + 1) as float64) / (count as float64);
		const base = direction(random);
		const along = random.unit();
		const spin = random.unit();
		d.particles.push({
			pos: from.plus(travel.times(along)).plus(point(0, rowHeight * 0.5)),
			speed: point(
				base.x * 0.5 * 3 * PARTICLE_SPEED,
				(0.4 + Math.abs(base.y)) * 3 * PARTICLE_SPEED,
			),
			rotation: (spin - 0.5) * (Math.PI / 2) * PARTICLE_CURL,
			lifetime: share * PARTICLE_LIFETIME,
		});
	}
	d.spawnedFrom = center;
}

export function spray(
	this d: Dust,
	random: Random,
	center: Point,
	rowHeight: float64,
	dt: float64,
): boolean {
	d.age(dt);
	if (center != d.spawnedFrom) { d.spawn(random, center, rowHeight); }
	return d.particles.length > 0;
}

export function alpha(this p: Particle): float64 {
	return (p.lifetime / PARTICLE_LIFETIME) * PARTICLE_OPACITY;
}
