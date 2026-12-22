const CU2QU_MAX_ERR = 1.0;

export class C {
	re: float64;
	im: float64;
	constructor(re: float64, im: float64) {
		this.re = re;
		this.im = im;
	}
}

export function add(a: C, b: C): C {
	return new C(a.re + b.re, a.im + b.im);
}
export function sub(a: C, b: C): C {
	return new C(a.re - b.re, a.im - b.im);
}
export function mul(a: C, k: float64): C {
	return new C(a.re * k, a.im * k);
}
function abs(a: C): float64 {
	return Math.sqrt(a.re * a.re + a.im * a.im);
}
export function same(a: C, b: C): boolean {
	return a.re == b.re && a.im == b.im;
}

function cubicFarthestFitInside(
	p0: C,
	p1: C,
	p2: C,
	p3: C,
	tolerance: float64,
): boolean {
	if (abs(p2) <= tolerance && abs(p1) <= tolerance) {
		return true;
	}
	const mid = mul(add(add(p0, mul(add(p1, p2), 3)), p3), 0.125);
	if (abs(mid) > tolerance) {
		return false;
	}
	const deriv3 = mul(sub(sub(add(p3, p2), p1), p0), 0.125);
	return (
		cubicFarthestFitInside(
			p0,
			mul(add(p0, p1), 0.5),
			sub(mid, deriv3),
			mid,
			tolerance,
		) &&
		cubicFarthestFitInside(
			mid,
			add(mid, deriv3),
			mul(add(p2, p3), 0.5),
			p3,
			tolerance,
		)
	);
}

function calcIntersect(a: C, b: C, c: C, d: C): C | null {
	const ab = sub(b, a);
	const cd = sub(d, c);
	const p = new C(-ab.im, ab.re);
	const dot = (v1: C, v2: C): float64 => v1.re * v2.re + v1.im * v2.im;
	const denominator = dot(p, cd);
	if (denominator == 0) {
		return null;
	}
	return add(c, mul(cd, dot(p, sub(a, c)) / denominator));
}

function cubicApproxQuadratic(cubic: C[], tolerance: float64): C[] | null {
	const q1 = calcIntersect(cubic[0], cubic[1], cubic[2], cubic[3]);
	if (q1 === null) {
		return null;
	}
	const c0 = cubic[0];
	const c3 = cubic[3];
	const c1 = add(c0, mul(sub(q1, c0), 2.0 / 3.0));
	const c2 = add(c3, mul(sub(q1, c3), 2.0 / 3.0));
	if (
		!cubicFarthestFitInside(
			new C(0, 0),
			sub(c1, cubic[1]),
			sub(c2, cubic[2]),
			new C(0, 0),
			tolerance,
		)
	) {
		return null;
	}
	return [c0, q1, c3];
}

function splitCubic(p: C[], n: int32): C[][] {
	const c = mul(sub(p[1], p[0]), 3);
	const b = sub(mul(sub(p[2], p[1]), 3), c);
	const d = p[0];
	const a = sub(sub(sub(p[3], d), c), b);
	const dt = 1.0 / (n as float64);
	const delta2 = dt * dt;
	const delta3 = dt * delta2;
	const out: C[][] = [];
	for (let i = 0; i < n; i++) {
		const t1 = (i as float64) * dt;
		const t1sq = t1 * t1;
		const a1 = mul(a, delta3);
		const b1 = mul(add(mul(a, 3 * t1), b), delta2);
		const c1 = mul(add(add(mul(b, 2 * t1), c), mul(a, 3 * t1sq)), dt);
		const d1 = add(add(add(mul(a, t1 * t1sq), mul(b, t1sq)), mul(c, t1)), d);
		const q1 = add(mul(c1, 1.0 / 3.0), d1);
		const q2 = add(mul(add(b1, c1), 1.0 / 3.0), q1);
		out.push([d1, q1, q2, add(add(add(a1, d1), c1), b1)]);
	}
	return out;
}

function cubicApproxControl(t: float64, p: C[]): C {
	const p1 = add(p[0], mul(sub(p[1], p[0]), 1.5));
	const p2 = add(p[3], mul(sub(p[2], p[3]), 1.5));
	return add(p1, mul(sub(p2, p1), t));
}

function cubicApproxSpline(
	cubic: C[],
	n: int32,
	tolerance: float64,
): C[] | null {
	if (n == 1) {
		return cubicApproxQuadratic(cubic, tolerance);
	}
	const cubics = splitCubic(cubic, n);
	let nextCubic = cubics[0];
	let nextQ1 = cubicApproxControl(0, nextCubic);
	let q2 = cubic[0];
	let d1 = new C(0, 0);
	const spline: C[] = [cubic[0], nextQ1];
	for (let i = 1; i <= n; i++) {
		const [_c0, c1, c2, c3] = nextCubic;
		const q0 = q2;
		const q1 = nextQ1;
		if (i < n) {
			nextCubic = cubics[i];
			nextQ1 = cubicApproxControl(
				(i as float64) / ((n - 1) as float64),
				nextCubic,
			);
			spline.push(nextQ1);
			q2 = mul(add(q1, nextQ1), 0.5);
		} else {
			q2 = c3;
		}
		const d0 = d1;
		d1 = sub(q2, c3);
		if (
			abs(d1) > tolerance ||
			!cubicFarthestFitInside(
				d0,
				sub(add(q0, mul(sub(q1, q0), 2.0 / 3.0)), c1),
				sub(add(q2, mul(sub(q1, q2), 2.0 / 3.0)), c2),
				d1,
				tolerance,
			)
		) {
			return null;
		}
	}
	spline.push(cubic[3]);
	return spline;
}

export function curveToQuadratic(cubic: C[]): C[] {
	for (let n = 1; n <= 100; n++) {
		const spline = cubicApproxSpline(cubic, n, CU2QU_MAX_ERR);
		if (spline !== null) {
			return spline;
		}
	}
	throw new Error("no quadratic spline fits a cubic within 1 unit");
}
