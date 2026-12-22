export struct Point {
	x: float64;
	y: float64;
}

export function point(x: float64, y: float64): Point {
	return { x: x, y: y };
}

export function plus(this a: Point, b: Point): Point {
	return point(a.x + b.x, a.y + b.y);
}

export function minus(this a: Point, b: Point): Point {
	return point(a.x - b.x, a.y - b.y);
}

export function times(this p: Point, by: float64): Point {
	return point(p.x * by, p.y * by);
}

export function dot(this a: Point, b: Point): float64 {
	return a.x * b.x + a.y * b.y;
}

export function length(this p: Point): float64 {
	return Math.hypot(p.x, p.y);
}

export function normalized(this p: Point): Point {
	const l = p.length();
	return point(p.x / l, p.y / l);
}

export function rotated(this p: Point, by: float64): Point {
	const sin = Math.sin(by);
	const cos = Math.cos(by);
	return point(p.x * cos - p.y * sin, p.x * sin + p.y * cos);
}

export function middle(this points: Point[]): Point {
	let sum = point(0, 0);
	for (const p of points) { sum = sum.plus(p); }
	return sum.times(1.0 / points.length);
}

export function inCells(this p: Point, cell: Point): Point {
	return point(p.x / cell.x, p.y / cell.y);
}

export function inPixels(this p: Point, cell: Point): Point {
	return point(p.x * cell.x, p.y * cell.y);
}
