import { Pt } from "./glyph";
import { C, add, curveToQuadratic, mul, same, sub } from "./quadratics";

export const EM = 1000.0;
const GRID = 24.0;

export class Drawn {
	contours: Pt[][] = [];
	current: Pt[] = [];
	at: C = new C(0, 0);
}

function placed(p: C): C {
	return new C((p.re * EM) / GRID, EM - (p.im * EM) / GRID);
}

function moveTo(this d: Drawn, p: C): void {
	d.current = [{ x: placed(p).re, y: placed(p).im, on: true }];

	d.at = placed(p);
}
function lineTo(this d: Drawn, p: C): void {
	d.current.push({ x: placed(p).re, y: placed(p).im, on: true });
	d.at = placed(p);
}
function qCurveTo(this d: Drawn, control: C, end: C): void {
	d.current.push({ x: placed(control).re, y: placed(control).im, on: false });
	d.lineTo(end);
}
function curveTo(this d: Drawn, c1: C, c2: C, end: C): void {
	const spline = curveToQuadratic([d.at, placed(c1), placed(c2), placed(end)]);
	for (let i = 1; i < spline.length - 1; i++) {
		d.current.push({ x: spline[i].re, y: spline[i].im, on: false });
	}
	d.current.push({
		x: spline[spline.length - 1].re,
		y: spline[spline.length - 1].im,
		on: true,
	});
	d.at = placed(end);
}
function closePath(this d: Drawn): void {
	const c = d.current;
	if (
		c.length > 1 &&
		c[0].x == c[c.length - 1].x &&
		c[0].y == c[c.length - 1].y &&
		c[c.length - 1].on
	) {
		c.pop();
	}
	if (c.length > 1) {
		d.contours.push(c);
	}
	d.current = [];
}

function arcTo(
	this d: Drawn,
	from: C,
	rxIn: float64,
	ryIn: float64,
	rotation: float64,
	large: boolean,
	sweep: boolean,
	to: C,
): void {
	let rx = Math.abs(rxIn);
	let ry = Math.abs(ryIn);
	if (rx == 0 || ry == 0 || same(from, to)) {
		return;
	}
	const angle = (rotation * Math.PI) / 180;
	const rotate = (p: C, a: float64): C =>
		new C(
			p.re * Math.cos(a) - p.im * Math.sin(a),
			p.re * Math.sin(a) + p.im * Math.cos(a),
		);
	const mid = rotate(mul(sub(from, to), 0.5), -angle);
	const radiiScale =
		(mid.re * mid.re) / (rx * rx) + (mid.im * mid.im) / (ry * ry);
	if (radiiScale > 1) {
		rx *= Math.sqrt(radiiScale);
		ry *= Math.sqrt(radiiScale);
	}
	const toUnit = (p: C): C => {
		const r = rotate(p, -angle);
		return new C(r.re / rx, r.im / ry);
	};
	let point1 = toUnit(from);
	let point2 = toUnit(to);
	let delta = sub(point2, point1);
	const dd = delta.re * delta.re + delta.im * delta.im;
	let scale = Math.sqrt(Math.max(1 / dd - 0.25, 0));
	if (sweep == large) {
		scale = -scale;
	}
	delta = mul(delta, scale);
	const center = add(mul(add(point1, point2), 0.5), new C(-delta.im, delta.re));
	point1 = sub(point1, center);
	point2 = sub(point2, center);
	const theta1 = Math.atan2(point1.im, point1.re);
	let thetaArc = Math.atan2(point2.im, point2.re) - theta1;
	if (thetaArc < 0 && sweep) {
		thetaArc += 2 * Math.PI;
	} else if (thetaArc > 0 && !sweep) {
		thetaArc -= 2 * Math.PI;
	}
	const fromUnit = (p: C): C => rotate(new C(p.re * rx, p.im * ry), angle);
	const segments = Math.ceil(
		Math.abs(thetaArc / (Math.PI / 2 + 0.001)),
	) as int32;
	for (let i = 0; i < segments; i++) {
		const start = theta1 + ((i as float64) * thetaArc) / (segments as float64);
		const end =
			theta1 + (((i + 1) as float64) * thetaArc) / (segments as float64);
		const t = (4.0 / 3.0) * Math.tan(0.25 * (end - start));
		const c1 = add(
			new C(
				Math.cos(start) - t * Math.sin(start),
				Math.sin(start) + t * Math.cos(start),
			),
			center,
		);
		const target = add(new C(Math.cos(end), Math.sin(end)), center);
		const c2 = add(target, new C(t * Math.sin(end), -t * Math.cos(end)));
		d.curveTo(fromUnit(c1), fromUnit(c2), fromUnit(target));
	}
}

function tokens(path: string): string[] {
	const out: string[] = [];
	let i = 0;
	let command = "";
	let arcArg = 0;
	while (i < path.length) {
		const ch = path[i];
		if ("MmZzLlHhVvCcSsQqTtAa".includes(ch)) {
			out.push(ch);
			command = ch.toUpperCase();
			arcArg = 0;
			i++;
			continue;
		}
		if (ch == " " || ch == "," || ch == "\t" || ch == "\n" || ch == "\r") {
			i++;
			continue;
		}
		if (command == "A" && (arcArg % 7 == 3 || arcArg % 7 == 4)) {
			out.push(ch);
			arcArg++;
			i++;
			continue;
		}
		let j = i;
		if (path[j] == "-" || path[j] == "+") {
			j++;
		}
		let dot = false;
		while (
			j < path.length &&
			((path[j] >= "0" && path[j] <= "9") || (path[j] == "." && !dot))
		) {
			if (path[j] == ".") {
				dot = true;
			}
			j++;
		}
		if (j < path.length && (path[j] == "e" || path[j] == "E")) {
			j++;
			if (path[j] == "-" || path[j] == "+") {
				j++;
			}
			while (j < path.length && path[j] >= "0" && path[j] <= "9") {
				j++;
			}
		}
		if (j == i) {
			throw new Error(`cannot read the path at '${path.slice(i, i + 12)}'`);
		}
		out.push(path.slice(i, j));
		arcArg++;
		i = j;
	}
	return out;
}

export function drawnPath(path: string, d: Drawn): void {
	const t = tokens(path);
	let i = 0;
	let command = "";
	let absolute = true;
	let lastCommand = "";
	let current = new C(0, 0);
	let start: C | null = null;
	let lastControl = new C(0, 0);
	const num = (): float64 => parseFloat(t[i++]);
	const pt = (): C => {
		const x = num();
		return new C(x, num());
	};
	while (i < t.length) {
		if ("MmZzLlHhVvCcSsQqTtAa".includes(t[i]) && t[i].length == 1) {
			lastCommand = command;
			absolute = t[i] == t[i].toUpperCase();
			command = t[i].toUpperCase();
			i++;
		} else {
			lastCommand = command;
		}
		if (command == "M") {
			const p = pt();
			current = absolute ? p : add(current, p);
			if (start !== null) {
				d.closePathOpen();
			}
			d.moveTo(current);
			start = current;
			command = "L";
		} else if (command == "Z") {
			if (start === null) {
				throw new Error("Z with no open contour");
			}
			if (!same(current, start)) {
				d.lineTo(start);
			}
			d.closePath();
			current = start;
			start = null;
			command = "";
		} else if (command == "L") {
			const p = pt();
			current = absolute ? p : add(current, p);
			d.lineTo(current);
		} else if (command == "H") {
			const x = num();
			current = new C(absolute ? x : current.re + x, current.im);
			d.lineTo(current);
		} else if (command == "V") {
			const y = num();
			current = new C(current.re, absolute ? y : current.im + y);
			d.lineTo(current);
		} else if (command == "C" || command == "S") {
			let c1 =
				command == "S"
					? lastCommand == "C" || lastCommand == "S"
						? sub(mul(current, 2), lastControl)
						: current
					: pt();
			if (command == "C" && !absolute) {
				c1 = add(c1, current);
			}
			let c2 = pt();
			let end = pt();
			if (!absolute) {
				c2 = add(c2, current);
				end = add(end, current);
			}
			d.curveTo(c1, c2, end);
			current = end;
			lastControl = c2;
		} else if (command == "Q" || command == "T") {
			let control =
				command == "T"
					? lastCommand == "Q" || lastCommand == "T"
						? sub(mul(current, 2), lastControl)
						: current
					: pt();
			if (command == "Q" && !absolute) {
				control = add(control, current);
			}
			let end = pt();
			if (!absolute) {
				end = add(end, current);
			}
			d.qCurveTo(control, end);
			current = end;
			lastControl = control;
		} else if (command == "A") {
			const rx = num();
			const ry = num();
			const rotation = num();
			const large = t[i++] == "1";
			const sweep = t[i++] == "1";
			let end = pt();
			if (!absolute) {
				end = add(end, current);
			}
			d.arcTo(current, rx, ry, rotation, large, sweep, end);
			current = end;
		} else {
			throw new Error(`implicit command after Z in '${path.slice(0, 24)}…'`);
		}
	}
	if (start !== null) {
		d.closePathOpen();
	}
}

function closePathOpen(this d: Drawn): void {
	if (d.current.length > 1) {
		d.contours.push(d.current);
	}
	d.current = [];
}

export function pathsOf(svg: string): string[] {
	const out: string[] = [];
	let at = 0;
	while (true) {
		const tag = svg.indexOf("<path", at);
		if (tag < 0) {
			break;
		}
		const close = svg.indexOf(">", tag);
		const element = svg.slice(tag, close);
		const attr = element.indexOf(' d="');
		if (attr >= 0) {
			out.push(element.slice(attr + 4, element.indexOf('"', attr + 4)));
		}
		at = close;
	}
	if (out.length == 0) {
		throw new Error("no path in agent icon");
	}
	return out;
}
