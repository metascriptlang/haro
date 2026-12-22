import { Pt } from "./glyph";

function area(poly: Pt[]): float64 {
	let sum = 0.0;
	for (let i = 0; i < poly.length; i++) {
		const a = poly[i];
		const b = poly[(i + 1) % poly.length];
		sum += a.x * b.y - b.x * a.y;
	}
	return sum / 2;
}

function inside(p: Pt, poly: Pt[]): boolean {
	let hit = false;
	for (let i = 0; i < poly.length; i++) {
		const a = poly[i];
		const b = poly[(i + 1) % poly.length];
		if (
			a.y > p.y != b.y > p.y &&
			p.x < a.x + ((p.y - a.y) * (b.x - a.x)) / (b.y - a.y)
		) {
			hit = !hit;
		}
	}
	return hit;
}

function reversed(c: Pt[]): Pt[] {
	const out: Pt[] = [c[0]];
	for (let i = c.length - 1; i > 0; i--) {
		out.push(c[i]);
	}
	return out;
}

export function nonZero(contours: Pt[][]): Pt[][] {
	return contours.map((c: Pt[], i: number): Pt[] => {
		const depth = contours.filter(
			(other: Pt[], j: number): boolean => j != i && inside(c[0], other),
		).length;
		const clockwise = area(c) < 0;
		return clockwise == (depth % 2 == 0) ? c : reversed(c);
	});
}

function quadExtrema(
	a: float64,
	b: float64,
	c: float64,
	ref out: float64[],
): void {
	const denominator = a - 2 * b + c;
	if (denominator == 0) {
		return;
	}
	const t = (a - b) / denominator;
	if (t > 0 && t < 1) {
		out.push((1 - t) * (1 - t) * a + 2 * (1 - t) * t * b + t * t * c);
	}
}

function bounds(contours: Pt[][]): [float64, float64, float64, float64] {
	let xs: float64[] = [];
	let ys: float64[] = [];
	for (const c of contours) {
		const n = c.length;
		for (let i = 0; i < n; i++) {
			const p = c[i];
			if (p.on) {
				xs.push(p.x);
				ys.push(p.y);
				continue;
			}
			const prev = c[(i + n - 1) % n];
			const next = c[(i + 1) % n];
			const from = prev.on
				? prev
				: { x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2, on: true };
			const to = next.on
				? next
				: { x: (next.x + p.x) / 2, y: (next.y + p.y) / 2, on: true };
			xs.push(from.x);
			xs.push(to.x);
			ys.push(from.y);
			ys.push(to.y);
			quadExtrema(from.x, p.x, to.x, xs);
			quadExtrema(from.y, p.y, to.y, ys);
		}
	}
	return [Math.min(...xs), Math.min(...ys), Math.max(...xs), Math.max(...ys)];
}

export function turned(contours: Pt[][], degrees: float64): Pt[][] {
	const a = (-degrees * Math.PI) / 180;
	const [left, bottom, _right, top] = bounds(contours);
	const cx = left + (top - bottom) / 2;
	const cy = (top + bottom) / 2;
	const cos = Math.cos(a);
	const sin = Math.sin(a);
	const dx = cx - cx * cos + cy * sin;
	const dy = cy - cx * sin - cy * cos;
	return contours.map((c: Pt[]): Pt[] =>
		c.map(
			(p: Pt): Pt => ({
				x: cos * p.x + -sin * p.y + dx,
				y: sin * p.x + cos * p.y + dy,
				on: p.on,
			}),
		),
	);
}
