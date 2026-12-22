import { Action, Keybind } from "../input/bindings";
import { Held } from "../input/paste";
import { Pointer, Spot } from "../input/pointer";
import { Wheel } from "../input/wheel";
import { KeyMod } from "../keys/keys";
import { MouseGeometry, scrollBottom } from "../vt/vt";
import { Direction } from "../workspace/workspace";
import { MouseButton } from "./mouseButton";
import { Term, TermError, fit, vtFailed, vtOf } from "./term";

export enum ClipRead {
	Paste,
	Answer,
}

export struct Asks {
	copy: string | null;
	opens: Vec<string>;
	actions: Vec<Action>;
	views: Vec<string>;
	reads: int32;
	close: boolean;
}

export function none(this typeof Asks): Asks {
	return {
		copy: null,
		opens: [],
		actions: [],
		views: [],
		reads: 0,
		close: false,
	};
}

export struct Hit {
	at: Spot;
	x: float64;
	y: float64;
	scale: float64;
	mods: BitSet<KeyMod>;
	cell: MouseGeometry;
}

export interface Controls {
	pointer: Pointer;
	wheel: Wheel;
	held: Held | null;
	reading: string | null;
	button: MouseButton;
	autoscroll: int32;
	keybinds: Vec<Keybind>;
	consumedKey: string;
	ended: boolean;
	asks: Asks;
	waiting: Vec<ClipRead>;
	openSides: BitSet<Direction>;
}

export function open(this typeof Controls): Controls {
	return {
		pointer: Pointer.open(),
		wheel: Wheel.open(),
		held: null,
		reading: null,
		button: MouseButton.None,
		autoscroll: 0,
		keybinds: [],
		consumedKey: "",
		ended: false,
		asks: Asks.none(),
		waiting: [],
		openSides: Direction.Left | Direction.Right | Direction.Up | Direction.Down,
	};
}

export function takeAsks(this c: Controls): Asks {
	const asks = c.asks;
	c.asks = Asks.none();
	return asks;
}

export function askRead(this c: Controls, kind: ClipRead): void {
	c.waiting.push(kind);
	c.asks.reads += 1;
}

export function holding(this c: Controls): boolean {
	return c.held !== null || c.reading !== null || c.ended;
}

export function refit(
	this c: Controls,
	t: Term,
	cols: int32,
	rows: int32,
	cellWidth: int32 = 0,
	cellHeight: int32 = 0,
): Result<boolean, TermError> {
	const reflows = cols != t.cols;
	const fitted = t.fit(cols, rows, cellWidth, cellHeight);
	const vt = t.vtOf();
	if (fitted.ok && reflows && vt !== null) { try c.pointer.clear(vt); }
	return fitted;
}

export function typed(this c: Controls, t: Term): Result<boolean, TermError> {
	const vt = t.vtOf();
	if (vt === null) { return Result.ok(false); }
	const bottom = try vt.atBottom();
	if (c.pointer.sel === null && bottom) { return Result.ok(false); }
	try c.pointer.clear(vt);
	vt.scrollBottom();
	return Result.ok(true);
}
