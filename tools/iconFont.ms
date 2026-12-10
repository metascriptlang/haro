import { argv, exit } from "std/process";
import { readFile, readFileBytes, writeFileBytes } from "std/fs";


const LUCIDE: int32[] = [0xE11D, 0xE13D, 0xE06D, 0xE06F, 0xE12A, 0xE154, 0xE181, 0xE0E2, 0xE1B2,
	0xE1BB, 0xE345, 0xE10A, 0xE077, 0xE226, 0xE098, 0xE439, 0xE113, 0xE11B, 0xE046];
const AGENTS: [int32, string][] = [[0xF500, "claudecode.svg"], [0xF501, "codex.svg"], [0xF502, "pi.svg"]];
const TERMINAL: int32 = 0xF503;
const TERMINAL_PATH = "M5.5 3H18.5C20.43 3 22 4.57 22 6.5V17.5C22 19.43 20.43 21 18.5 21H5.5" +
	"C3.57 21 2 19.43 2 17.5V6.5C2 4.57 3.57 3 5.5 3Z" +
	"M6.3 8.4L7.7 7L12.7 12L7.7 17L6.3 15.6L9.9 12Z" +
	"M13 15.2H18V17.2H13Z";
const SERVER: int32 = 0xF504;
const SEARCH: int32 = 0xF505;
const SEARCH_PATH = "M20 11A9 9 0 1 1 2 11A9 9 0 1 1 20 11ZM18 11A7 7 0 1 0 4 11A7 7 0 1 0 18 11ZM18.07 16.66L21.71 20.29A1 1 0 0 1 20.29 21.71L16.66 18.07Z";
const EM = 1000.0;
const GRID = 24.0;
const SPINNER: int32 = 0xE10A;
const SPINNER_FRAMES: int32 = 12;
const FIRST_FRAME: int32 = 0xF510;
const CU2QU_MAX_ERR = 1.0;

function serverPaths(): string[] {
	return [2, 14].map((y: int32): string =>
		`M4 ${y - 1}H20A3 3 0 0 1 23 ${y + 2}V${y + 6}A3 3 0 0 1 20 ${y + 9}H4` +
		`A3 3 0 0 1 1 ${y + 6}V${y + 2}A3 3 0 0 1 4 ${y - 1}Z` +
		`M4 ${y + 1}A1 1 0 0 0 3 ${y + 2}V${y + 6}A1 1 0 0 0 4 ${y + 7}H20` +
		`A1 1 0 0 0 21 ${y + 6}V${y + 2}A1 1 0 0 0 20 ${y + 1}Z` +
		`M6 ${y + 3}A1 1 0 1 1 6 ${y + 5}A1 1 0 1 1 6 ${y + 3}Z`);
}


function u16(b: Uint8Array, at: int32): int32 { return ((b[at] as int32) << 8) | (b[at + 1] as int32); }
function i16(b: Uint8Array, at: int32): int32 { const v = u16(b, at); return v >= 0x8000 ? v - 0x10000 : v; }
function u32(b: Uint8Array, at: int32): int64 { return (u16(b, at) as int64) * 65536 + (u16(b, at + 2) as int64); }

class Out {
	bytes: uint8[] = [];
}

function put8(this o: Out, v: int32): void { o.bytes.push((v & 0xFF) as uint8); }
function put16(this o: Out, v: int32): void { o.put8(v >> 8); o.put8(v); }
function put32(this o: Out, v: int64): void { o.put16(((v >> 16) & 0xFFFF) as int32); o.put16((v & 0xFFFF) as int32); }
function putAll(this o: Out, b: uint8[]): void { for (const x of b) { o.bytes.push(x); } }
function pad4(this o: Out): void { while (o.bytes.length % 4 != 0) { o.put8(0); } }


interface Table {
	tag: string;
	at: int32;
	length: int32;
}

class Font {
	b: Uint8Array;
	tables: Table[] = [];

	constructor(b: Uint8Array) {
		this.b = b;
		const count = u16(b, 4);
		for (let i = 0; i < count; i++) {
			const at = 12 + i * 16;
			const tag = String.fromCharCode(b[at], b[at + 1], b[at + 2], b[at + 3]);
			this.tables.push({ tag, at: u32(b, at + 8) as int32, length: u32(b, at + 12) as int32 });
		}
	}
}

function table(this f: Font, tag: string): Table {
	const t = f.tables.find((x: Table): boolean => x.tag == tag);
	if (t === undefined) { throw new Error(`the font has no ${tag} table`); }
	return t;
}

function raw(this f: Font, tag: string): uint8[] {
	const t = f.table(tag);
	const out: uint8[] = [];
	for (let i = 0; i < t.length; i++) { out.push(f.b[t.at + i]); }
	return out;
}

function glyphCount(this f: Font): int32 { return u16(f.b, f.table("maxp").at + 4); }

function glyphRange(this f: Font, gid: int32): [int32, int32] {
	const long = i16(f.b, f.table("head").at + 50) == 1;
	const loca = f.table("loca").at;
	const glyf = f.table("glyf").at;
	if (long) { return [glyf + (u32(f.b, loca + gid * 4) as int32), glyf + (u32(f.b, loca + gid * 4 + 4) as int32)]; }
	return [glyf + u16(f.b, loca + gid * 2) * 2, glyf + u16(f.b, loca + gid * 2 + 2) * 2];
}

function glyphBytes(this f: Font, gid: int32): uint8[] {
	const [from, to] = f.glyphRange(gid);
	const out: uint8[] = [];
	for (let i = from; i < to; i++) { out.push(f.b[i]); }
	if (out.length >= 10 && i16(f.b, from) < 0) { throw new Error(`glyph ${gid} is composite, which this subset does not carry`); }
	return out;
}

function advance(this f: Font, gid: int32): int32 {
	const metrics = u16(f.b, f.table("hhea").at + 34);
	const hmtx = f.table("hmtx").at;
	return u16(f.b, hmtx + Math.min(gid, metrics - 1) * 4);
}

function glyphOf(this f: Font, code: int32): int32 {
	const cmap = f.table("cmap").at;
	const count = u16(f.b, cmap + 2);
	for (let i = 0; i < count; i++) {
		const sub = cmap + (u32(f.b, cmap + 8 + i * 8) as int32);
		const format = u16(f.b, sub);
		if (format == 12) {
			const groups = u32(f.b, sub + 12) as int32;
			for (let g = 0; g < groups; g++) {
				const at = sub + 16 + g * 12;
				const first = u32(f.b, at) as int32;
				const last = u32(f.b, at + 4) as int32;
				if (code >= first && code <= last) { return (u32(f.b, at + 8) as int32) + code - first; }
			}
		} else if (format == 4) {
			const segs = u16(f.b, sub + 6) / 2;
			const ends = sub + 14;
			const starts = ends + segs * 2 + 2;
			const deltas = starts + segs * 2;
			const offsets = deltas + segs * 2;
			for (let s = 0; s < segs; s++) {
				if (code > u16(f.b, ends + s * 2) || code < u16(f.b, starts + s * 2)) { continue; }
				const offset = u16(f.b, offsets + s * 2);
				if (offset == 0) { return (code + i16(f.b, deltas + s * 2)) & 0xFFFF; }
				const g = u16(f.b, offsets + s * 2 + offset + (code - u16(f.b, starts + s * 2)) * 2);
				return g == 0 ? 0 : (g + i16(f.b, deltas + s * 2)) & 0xFFFF;
			}
		}
	}
	throw new Error(`the font maps no glyph to U+${code.toString(16)}`);
}


interface Pt {
	x: float64;
	y: float64;
	on: boolean;
}

function decodedGlyph(b: uint8[]): Pt[][] {
	if (b.length == 0) { return []; }
	const g = new Uint8Array(b.length);
	for (let i = 0; i < b.length; i++) { g[i] = b[i]; }
	const contours = i16(g, 0);
	const ends: int32[] = [];
	for (let c = 0; c < contours; c++) { ends.push(u16(g, 10 + c * 2)); }
	const total = ends[ends.length - 1] + 1;
	let at = 10 + contours * 2;
	at += 2 + u16(g, at);
	const flags: int32[] = [];
	while (flags.length < total) {
		const flag = g[at++];
		flags.push(flag);
		if ((flag & 8) != 0) {
			const repeat = g[at++];
			for (let r = 0; r < repeat; r++) { flags.push(flag); }
		}
	}
	const xs: int32[] = [];
	let x = 0;
	for (const flag of flags) {
		if ((flag & 2) != 0) { const d = g[at++] as int32; x += (flag & 16) != 0 ? d : -d; }
		else if ((flag & 16) == 0) { x += i16(g, at); at += 2; }
		xs.push(x);
	}
	const out: Pt[][] = [];
	let y = 0;
	let current: Pt[] = [];
	for (let i = 0; i < total; i++) {
		const flag = flags[i];
		if ((flag & 4) != 0) { const d = g[at++] as int32; y += (flag & 32) != 0 ? d : -d; }
		else if ((flag & 32) == 0) { y += i16(g, at); at += 2; }
		current.push({ x: xs[i], y, on: (flag & 1) != 0 });
		if (i == ends[out.length]) { out.push(current); current = []; }
	}
	return out;
}

function otRound(v: float64): int32 { return Math.floor(v + 0.5) as int32; }

interface Box {
	xMin: int32;
	yMin: int32;
	xMax: int32;
	yMax: int32;
}

function encodedGlyph(contours: Pt[][]): [uint8[], Box] {
	const pts: Pt[] = [];
	const ends: int32[] = [];
	for (const c of contours) {
		for (const p of c) { pts.push({ x: otRound(p.x), y: otRound(p.y), on: p.on }); }
		ends.push(pts.length - 1);
	}
	const box: Box = { xMin: 0, yMin: 0, xMax: 0, yMax: 0 };
	if (pts.length == 0) { return [[], box]; }
	box.xMin = pts.map((p: Pt): int32 => p.x as int32).reduce((a: int32, v: int32): int32 => Math.min(a, v));
	box.xMax = pts.map((p: Pt): int32 => p.x as int32).reduce((a: int32, v: int32): int32 => Math.max(a, v));
	box.yMin = pts.map((p: Pt): int32 => p.y as int32).reduce((a: int32, v: int32): int32 => Math.min(a, v));
	box.yMax = pts.map((p: Pt): int32 => p.y as int32).reduce((a: int32, v: int32): int32 => Math.max(a, v));
	const o = new Out();
	o.put16(contours.length);
	o.put16(box.xMin); o.put16(box.yMin); o.put16(box.xMax); o.put16(box.yMax);
	for (const e of ends) { o.put16(e); }
	o.put16(0);
	for (const p of pts) { o.put8(p.on ? 1 : 0); }
	let last = 0;
	for (const p of pts) { o.put16(((p.x as int32) - last) & 0xFFFF); last = p.x as int32; }
	last = 0;
	for (const p of pts) { o.put16(((p.y as int32) - last) & 0xFFFF); last = p.y as int32; }
	return [o.bytes, box];
}


class C {
	re: float64;
	im: float64;
	constructor(re: float64, im: float64) { this.re = re; this.im = im; }
}

function add(a: C, b: C): C { return new C(a.re + b.re, a.im + b.im); }
function sub(a: C, b: C): C { return new C(a.re - b.re, a.im - b.im); }
function mul(a: C, k: float64): C { return new C(a.re * k, a.im * k); }
function abs(a: C): float64 { return Math.sqrt(a.re * a.re + a.im * a.im); }
function same(a: C, b: C): boolean { return a.re == b.re && a.im == b.im; }

function cubicFarthestFitInside(p0: C, p1: C, p2: C, p3: C, tolerance: float64): boolean {
	if (abs(p2) <= tolerance && abs(p1) <= tolerance) { return true; }
	const mid = mul(add(add(p0, mul(add(p1, p2), 3)), p3), 0.125);
	if (abs(mid) > tolerance) { return false; }
	const deriv3 = mul(sub(sub(add(p3, p2), p1), p0), 0.125);
	return cubicFarthestFitInside(p0, mul(add(p0, p1), 0.5), sub(mid, deriv3), mid, tolerance) &&
		cubicFarthestFitInside(mid, add(mid, deriv3), mul(add(p2, p3), 0.5), p3, tolerance);
}

function calcIntersect(a: C, b: C, c: C, d: C): C | null {
	const ab = sub(b, a);
	const cd = sub(d, c);
	const p = new C(-ab.im, ab.re);
	const dot = (v1: C, v2: C): float64 => v1.re * v2.re + v1.im * v2.im;
	const denominator = dot(p, cd);
	if (denominator == 0) { return null; }
	return add(c, mul(cd, dot(p, sub(a, c)) / denominator));
}

function cubicApproxQuadratic(cubic: C[], tolerance: float64): C[] | null {
	const q1 = calcIntersect(cubic[0], cubic[1], cubic[2], cubic[3]);
	if (q1 === null) { return null; }
	const c0 = cubic[0];
	const c3 = cubic[3];
	const c1 = add(c0, mul(sub(q1, c0), 2.0 / 3.0));
	const c2 = add(c3, mul(sub(q1, c3), 2.0 / 3.0));
	if (!cubicFarthestFitInside(new C(0, 0), sub(c1, cubic[1]), sub(c2, cubic[2]), new C(0, 0), tolerance)) { return null; }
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

function cubicApproxSpline(cubic: C[], n: int32, tolerance: float64): C[] | null {
	if (n == 1) { return cubicApproxQuadratic(cubic, tolerance); }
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
			nextQ1 = cubicApproxControl((i as float64) / ((n - 1) as float64), nextCubic);
			spline.push(nextQ1);
			q2 = mul(add(q1, nextQ1), 0.5);
		} else {
			q2 = c3;
		}
		const d0 = d1;
		d1 = sub(q2, c3);
		if (abs(d1) > tolerance || !cubicFarthestFitInside(d0, sub(add(q0, mul(sub(q1, q0), 2.0 / 3.0)), c1),
			sub(add(q2, mul(sub(q1, q2), 2.0 / 3.0)), c2), d1, tolerance)) {
			return null;
		}
	}
	spline.push(cubic[3]);
	return spline;
}

function curveToQuadratic(cubic: C[]): C[] {
	for (let n = 1; n <= 100; n++) {
		const spline = cubicApproxSpline(cubic, n, CU2QU_MAX_ERR);
		if (spline !== null) { return spline; }
	}
	throw new Error("no quadratic spline fits a cubic within 1 unit");
}

class Drawn {
	contours: Pt[][] = [];
	current: Pt[] = [];
	at: C = new C(0, 0);
}

function placed(p: C): C { return new C(p.re * EM / GRID, EM - p.im * EM / GRID); }

function moveTo(this d: Drawn, p: C): void { d.current = [{ x: placed(p).re, y: placed(p).im, on: true }]; d.at = placed(p); }
function lineTo(this d: Drawn, p: C): void { d.current.push({ x: placed(p).re, y: placed(p).im, on: true }); d.at = placed(p); }
function qCurveTo(this d: Drawn, control: C, end: C): void {
	d.current.push({ x: placed(control).re, y: placed(control).im, on: false });
	d.lineTo(end);
}
function curveTo(this d: Drawn, c1: C, c2: C, end: C): void {
	const spline = curveToQuadratic([d.at, placed(c1), placed(c2), placed(end)]);
	for (let i = 1; i < spline.length - 1; i++) { d.current.push({ x: spline[i].re, y: spline[i].im, on: false }); }
	d.current.push({ x: spline[spline.length - 1].re, y: spline[spline.length - 1].im, on: true });
	d.at = placed(end);
}
function closePath(this d: Drawn): void {
	const c = d.current;
	if (c.length > 1 && c[0].x == c[c.length - 1].x && c[0].y == c[c.length - 1].y && c[c.length - 1].on) { c.pop(); }
	if (c.length > 1) { d.contours.push(c); }
	d.current = [];
}

function arcTo(this d: Drawn, from: C, rxIn: float64, ryIn: float64, rotation: float64, large: boolean, sweep: boolean, to: C): void {
	let rx = Math.abs(rxIn);
	let ry = Math.abs(ryIn);
	if (rx == 0 || ry == 0 || same(from, to)) { return; }
	const angle = rotation * Math.PI / 180;
	const rotate = (p: C, a: float64): C => new C(p.re * Math.cos(a) - p.im * Math.sin(a), p.re * Math.sin(a) + p.im * Math.cos(a));
	const mid = rotate(mul(sub(from, to), 0.5), -angle);
	const radiiScale = mid.re * mid.re / (rx * rx) + mid.im * mid.im / (ry * ry);
	if (radiiScale > 1) { rx *= Math.sqrt(radiiScale); ry *= Math.sqrt(radiiScale); }
	const toUnit = (p: C): C => { const r = rotate(p, -angle); return new C(r.re / rx, r.im / ry); };
	let point1 = toUnit(from);
	let point2 = toUnit(to);
	let delta = sub(point2, point1);
	const dd = delta.re * delta.re + delta.im * delta.im;
	let scale = Math.sqrt(Math.max(1 / dd - 0.25, 0));
	if (sweep == large) { scale = -scale; }
	delta = mul(delta, scale);
	const center = add(mul(add(point1, point2), 0.5), new C(-delta.im, delta.re));
	point1 = sub(point1, center);
	point2 = sub(point2, center);
	const theta1 = Math.atan2(point1.im, point1.re);
	let thetaArc = Math.atan2(point2.im, point2.re) - theta1;
	if (thetaArc < 0 && sweep) { thetaArc += 2 * Math.PI; } else if (thetaArc > 0 && !sweep) { thetaArc -= 2 * Math.PI; }
	const fromUnit = (p: C): C => rotate(new C(p.re * rx, p.im * ry), angle);
	const segments = Math.ceil(Math.abs(thetaArc / (Math.PI / 2 + 0.001))) as int32;
	for (let i = 0; i < segments; i++) {
		const start = theta1 + (i as float64) * thetaArc / (segments as float64);
		const end = theta1 + ((i + 1) as float64) * thetaArc / (segments as float64);
		const t = (4.0 / 3.0) * Math.tan(0.25 * (end - start));
		const c1 = add(new C(Math.cos(start) - t * Math.sin(start), Math.sin(start) + t * Math.cos(start)), center);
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
		if (ch == " " || ch == "," || ch == "\t" || ch == "\n" || ch == "\r") { i++; continue; }
		if (command == "A" && (arcArg % 7 == 3 || arcArg % 7 == 4)) {
			out.push(ch);
			arcArg++;
			i++;
			continue;
		}
		let j = i;
		if (path[j] == "-" || path[j] == "+") { j++; }
		let dot = false;
		while (j < path.length && ((path[j] >= "0" && path[j] <= "9") || (path[j] == "." && !dot))) { if (path[j] == ".") { dot = true; } j++; }
		if (j < path.length && (path[j] == "e" || path[j] == "E")) {
			j++;
			if (path[j] == "-" || path[j] == "+") { j++; }
			while (j < path.length && path[j] >= "0" && path[j] <= "9") { j++; }
		}
		if (j == i) { throw new Error(`cannot read the path at '${path.slice(i, i + 12)}'`); }
		out.push(path.slice(i, j));
		arcArg++;
		i = j;
	}
	return out;
}

function drawnPath(path: string, d: Drawn): void {
	const t = tokens(path);
	let i = 0;
	let command = "";
	let absolute = true;
	let lastCommand = "";
	let current = new C(0, 0);
	let start: C | null = null;
	let lastControl = new C(0, 0);
	const num = (): float64 => parseFloat(t[i++]);
	const pt = (): C => { const x = num(); return new C(x, num()); };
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
			if (start !== null) { d.closePathOpen(); }
			d.moveTo(current);
			start = current;
			command = "L";
		} else if (command == "Z") {
			if (start === null) { throw new Error("Z with no open contour"); }
			if (!same(current, start)) { d.lineTo(start); }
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
			let c1 = command == "S" ? (lastCommand == "C" || lastCommand == "S" ? sub(mul(current, 2), lastControl) : current) : pt();
			if (command == "C" && !absolute) { c1 = add(c1, current); }
			let c2 = pt();
			let end = pt();
			if (!absolute) { c2 = add(c2, current); end = add(end, current); }
			d.curveTo(c1, c2, end);
			current = end;
			lastControl = c2;
		} else if (command == "Q" || command == "T") {
			let control = command == "T" ? (lastCommand == "Q" || lastCommand == "T" ? sub(mul(current, 2), lastControl) : current) : pt();
			if (command == "Q" && !absolute) { control = add(control, current); }
			let end = pt();
			if (!absolute) { end = add(end, current); }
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
			if (!absolute) { end = add(end, current); }
			d.arcTo(current, rx, ry, rotation, large, sweep, end);
			current = end;
		} else {
			throw new Error(`implicit command after Z in '${path.slice(0, 24)}…'`);
		}
	}
	if (start !== null) { d.closePathOpen(); }
}

function closePathOpen(this d: Drawn): void {
	if (d.current.length > 1) { d.contours.push(d.current); }
	d.current = [];
}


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
		if ((a.y > p.y) != (b.y > p.y) && p.x < a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y)) { hit = !hit; }
	}
	return hit;
}

function reversed(c: Pt[]): Pt[] {
	const out: Pt[] = [c[0]];
	for (let i = c.length - 1; i > 0; i--) { out.push(c[i]); }
	return out;
}

function nonZero(contours: Pt[][]): Pt[][] {
	return contours.map((c: Pt[], i: number): Pt[] => {
		const depth = contours.filter((other: Pt[], j: number): boolean => j != i && inside(c[0], other)).length;
		const clockwise = area(c) < 0;
		return clockwise == (depth % 2 == 0) ? c : reversed(c);
	});
}

function svgGlyph(paths: string[]): Pt[][] {
	const d = new Drawn();
	for (const path of paths) { drawnPath(path, d); }
	return nonZero(d.contours);
}

function pathsOf(svg: string): string[] {
	const out: string[] = [];
	let at = 0;
	while (true) {
		const tag = svg.indexOf("<path", at);
		if (tag < 0) { break; }
		const close = svg.indexOf(">", tag);
		const element = svg.slice(tag, close);
		const attr = element.indexOf(' d="');
		if (attr >= 0) { out.push(element.slice(attr + 4, element.indexOf('"', attr + 4))); }
		at = close;
	}
	if (out.length == 0) { throw new Error("no path in agent icon"); }
	return out;
}


function quadExtrema(a: float64, b: float64, c: float64, ref out: float64[]): void {
	const denominator = a - 2 * b + c;
	if (denominator == 0) { return; }
	const t = (a - b) / denominator;
	if (t > 0 && t < 1) { out.push((1 - t) * (1 - t) * a + 2 * (1 - t) * t * b + t * t * c); }
}

function bounds(contours: Pt[][]): [float64, float64, float64, float64] {
	let xs: float64[] = [];
	let ys: float64[] = [];
	for (const c of contours) {
		const n = c.length;
		for (let i = 0; i < n; i++) {
			const p = c[i];
			if (p.on) { xs.push(p.x); ys.push(p.y); continue; }
			const prev = c[(i + n - 1) % n];
			const next = c[(i + 1) % n];
			const from = prev.on ? prev : { x: (prev.x + p.x) / 2, y: (prev.y + p.y) / 2, on: true };
			const to = next.on ? next : { x: (next.x + p.x) / 2, y: (next.y + p.y) / 2, on: true };
			xs.push(from.x); xs.push(to.x); ys.push(from.y); ys.push(to.y);
			quadExtrema(from.x, p.x, to.x, xs);
			quadExtrema(from.y, p.y, to.y, ys);
		}
	}
	return [Math.min(...xs), Math.min(...ys), Math.max(...xs), Math.max(...ys)];
}

function turned(contours: Pt[][], degrees: float64): Pt[][] {
	const a = -degrees * Math.PI / 180;
	const [left, bottom, _right, top] = bounds(contours);
	const cx = left + (top - bottom) / 2;
	const cy = (top + bottom) / 2;
	const cos = Math.cos(a);
	const sin = Math.sin(a);
	const dx = cx - cx * cos + cy * sin;
	const dy = cy - cx * sin - cy * cos;
	return contours.map((c: Pt[]): Pt[] => c.map((p: Pt): Pt => ({
		x: cos * p.x + -sin * p.y + dx,
		y: sin * p.x + cos * p.y + dy,
		on: p.on,
	})));
}


function checksum(b: uint8[]): int64 {
	let sum: int64 = 0;
	for (let i = 0; i < b.length; i += 4) {
		const at = (k: int32): int64 => k < b.length ? (b[k] as int64) : 0;
		const word = (at(i) << 24) | (at(i + 1) << 16) | (at(i + 2) << 8) | at(i + 3);
		sum = (sum + word) & 0xFFFFFFFF;
	}
	return sum;
}

function cmapFormat4(codes: int32[], gids: int32[]): uint8[] {
	const order = codes.map((c: int32, i: number): int32 => i as int32).sort((a: int32, b: int32): number => codes[a] - codes[b]);
	const segs = order.length + 1;
	const o = new Out();
	o.put16(4); o.put16(0); o.put16(0);
	o.put16(segs * 2);
	let power = 1;
	let log = 0;
	while (power * 2 <= segs) { power *= 2; log++; }
	o.put16(power * 2); o.put16(log); o.put16(segs * 2 - power * 2);
	for (const i of order) { o.put16(codes[i]); }
	o.put16(0xFFFF);
	o.put16(0);
	for (const i of order) { o.put16(codes[i]); }
	o.put16(0xFFFF);
	for (const i of order) { o.put16((gids[i] - codes[i]) & 0xFFFF); }
	o.put16(1);
	for (let s = 0; s < segs; s++) { o.put16(0); }
	const length = o.bytes.length;
	o.bytes[2] = ((length >> 8) & 0xFF) as uint8;
	o.bytes[3] = (length & 0xFF) as uint8;
	const cmap = new Out();
	cmap.put16(0); cmap.put16(2);
	cmap.put16(0); cmap.put16(3); cmap.put32(20);
	cmap.put16(3); cmap.put16(1); cmap.put32(20);
	cmap.putAll(o.bytes);
	return cmap.bytes;
}

interface Glyph {
	bytes: uint8[];
	advance: int32;
	lsb: int32;
	points: int32;
	contours: int32;
}

function written(f: Font, glyphs: Glyph[], codes: int32[], gids: int32[]): uint8[] {
	const glyf = new Out();
	const loca = new Out();
	for (const g of glyphs) {
		loca.put32(glyf.bytes.length);
		glyf.putAll(g.bytes);
		glyf.pad4();
	}
	loca.put32(glyf.bytes.length);
	const hmtx = new Out();
	for (const g of glyphs) { hmtx.put16(g.advance); hmtx.put16(g.lsb & 0xFFFF); }
	const head = f.raw("head");
	head[8] = 0; head[9] = 0; head[10] = 0; head[11] = 0;
	head[50] = 0; head[51] = 1;
	const hhea = f.raw("hhea");
	hhea[34] = ((glyphs.length >> 8) & 0xFF) as uint8;
	hhea[35] = (glyphs.length & 0xFF) as uint8;
	const maxp = f.raw("maxp");
	maxp[4] = ((glyphs.length >> 8) & 0xFF) as uint8;
	maxp[5] = (glyphs.length & 0xFF) as uint8;
	if (maxp.length >= 10) {
		const points = glyphs.map((g: Glyph): int32 => g.points).reduce((a: int32, v: int32): int32 => Math.max(a, v), 0);
		const contours = glyphs.map((g: Glyph): int32 => g.contours).reduce((a: int32, v: int32): int32 => Math.max(a, v), 0);
		maxp[6] = ((points >> 8) & 0xFF) as uint8; maxp[7] = (points & 0xFF) as uint8;
		maxp[8] = ((contours >> 8) & 0xFF) as uint8; maxp[9] = (contours & 0xFF) as uint8;
	}
	const post = f.raw("post").slice(0, 32);
	post[0] = 0; post[1] = 3; post[2] = 0; post[3] = 0;
	const tables: [string, uint8[]][] = [
		["OS/2", f.raw("OS/2")], ["cmap", cmapFormat4(codes, gids)], ["glyf", glyf.bytes], ["head", head], ["hhea", hhea],
		["hmtx", hmtx.bytes], ["loca", loca.bytes], ["maxp", maxp], ["name", f.raw("name")], ["post", post],
	];
	const o = new Out();
	o.put32(0x00010000);
	o.put16(tables.length);
	let power = 1;
	let log = 0;
	while (power * 2 <= tables.length) { power *= 2; log++; }
	o.put16(power * 16); o.put16(log); o.put16(tables.length * 16 - power * 16);
	let offset = 12 + tables.length * 16;
	let headAt = 0;
	for (const [tag, bytes] of tables) {
		for (let k = 0; k < 4; k++) { o.put8(tag.charCodeAt(k)); }
		o.put32(checksum(bytes));
		o.put32(offset);
		o.put32(bytes.length);
		if (tag == "head") { headAt = offset; }
		offset += (bytes.length + 3) & ~3;
	}
	for (const [_tag, bytes] of tables) { o.putAll(bytes); o.pad4(); }
	const adjustment = (0xB1B0AFBA - checksum(o.bytes)) & 0xFFFFFFFF;
	o.bytes[headAt + 8] = ((adjustment >> 24) & 0xFF) as uint8;
	o.bytes[headAt + 9] = ((adjustment >> 16) & 0xFF) as uint8;
	o.bytes[headAt + 10] = ((adjustment >> 8) & 0xFF) as uint8;
	o.bytes[headAt + 11] = (adjustment & 0xFF) as uint8;
	return o.bytes;
}

function glyphFrom(contours: Pt[][], advance: int32): Glyph {
	const [bytes, box] = encodedGlyph(contours);
	const points = contours.map((c: Pt[]): int32 => c.length).reduce((a: int32, v: int32): int32 => a + v, 0);
	return { bytes, advance, lsb: box.xMin, points, contours: contours.length };
}

export function iconFont(lucideTtf: string, svgDir: string): uint8[] {
	const read = readFileBytes(lucideTtf);
	if (!read.ok) { throw new Error(`cannot read ${lucideTtf}`); }
	const f = new Font(read.value);
	const source = LUCIDE.map((code: int32): int32 => f.glyphOf(code));
	const kept = [0, ...source.filter((g: int32, i: number): boolean => source.indexOf(g) == i).sort((a: int32, b: int32): number => a - b)];
	const glyphs: Glyph[] = kept.map((gid: int32): Glyph => {
		const contours = decodedGlyph(f.glyphBytes(gid));
		return { bytes: f.glyphBytes(gid), advance: f.advance(gid), lsb: contours.length == 0 ? 0 : i16(new Uint8Array(f.glyphBytes(gid)), 2),
			points: contours.map((c: Pt[]): int32 => c.length).reduce((a: int32, v: int32): int32 => a + v, 0), contours: contours.length };
	});
	const codes: int32[] = [...LUCIDE];
	const gids: int32[] = source.map((g: int32): int32 => kept.indexOf(g) as int32);
	const drawn = (code: int32, contours: Pt[][]): void => {
		codes.push(code);
		gids.push(glyphs.length);
		glyphs.push(glyphFrom(contours, EM as int32));
	};
	for (const [code, name] of AGENTS) {
		const svg = readFile(`${svgDir}/${name}`);
		if (!svg.ok) { throw new Error(`cannot read ${svgDir}/${name}`); }
		drawn(code, svgGlyph(pathsOf(svg.value)));
	}
	drawn(TERMINAL, svgGlyph([TERMINAL_PATH]));
	drawn(SERVER, svgGlyph(serverPaths()));
	drawn(SEARCH, svgGlyph([SEARCH_PATH]));
	const spinner = decodedGlyph(f.glyphBytes(f.glyphOf(SPINNER)));
	for (let i = 0; i < SPINNER_FRAMES; i++) { drawn(FIRST_FRAME + i, turned(spinner, (i as float64) * 360.0 / (SPINNER_FRAMES as float64))); }
	return written(f, glyphs, codes, gids);
}

function main(): int32 {
	if (argv.length != 4) {
		console.error("usage: iconFont <lucide-static/font/lucide.ttf> <icons-static-svg/icons> <out.ttf>");
		return 2;
	}
	const bytes = iconFont(argv[1], argv[2]);
	const out = new Uint8Array(bytes.length);
	for (let i = 0; i < bytes.length; i++) { out[i] = bytes[i]; }
	if (!writeFileBytes(argv[3], out).ok) { console.error(`cannot write ${argv[3]}`); return 1; }
	console.log(`${argv[3]}: ${bytes.length} bytes`);
	return 0;
}

exit(main());
