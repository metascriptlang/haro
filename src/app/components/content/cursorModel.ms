import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../../neon/src/core/signal";
import { GraphicsOp } from "../../../../../neon/src/render/graphics";
import { TileCell } from "../../../../../void/src/void2d/node";
import { CellInk } from "../../../grid/lines";
import { GlitchFrame, drawn, shapeOf } from "../../../term/cursor";
import { Trail, start } from "../../../term/trail";
import { Cursor, CursorLook, CursorShape, Rgb } from "../../../vt/vt";
import { CURSOR_TEXT } from "../../theme";
import { CellMetrics } from "../ui/cellText";

export interface CursorModel {
	metrics: CellMetrics;
	left: Accessor<number>;
	top: Accessor<number>;
	col: Accessor<number>;
	setCol: Setter<number>;
	row: Accessor<number>;
	setRow: Setter<number>;
	drawing: Accessor<GraphicsOp[]>;
	setDrawing: Setter<GraphicsOp[]>;
	dust: Accessor<TileCell[]>;
	setDust: Setter<TileCell[]>;
	trail: Trail;
	tint: Rgb;
	shownTint: Rgb;
	ink: CellInk | null;
	inked: (ink: CellInk | null) => void;
	frame: int32 | null;
	last: number;
	at: Cursor | null;
	hasVisiblePosition: boolean;
	look: CursorLook;
	focused: boolean;
	blinkOn: boolean;
	blinkTimer: number | null;
	lastReset: float64;
	burst: GlitchFrame[];
	burstStart: number;
	glitch: GlitchFrame | null;
	glitchOn: boolean;
	closed: boolean;
}

export function open(
	this typeof CursorModel,
	metrics: CellMetrics,
	left: Accessor<number>,
	top: Accessor<number>,
	tint: Rgb,
	inked: (ink: CellInk | null) => void,
): CursorModel {
	const [col, setCol] = createSignal<number>(0);
	const [row, setRow] = createSignal<number>(0);
	const [drawing, setDrawing] = createSignal<GraphicsOp[]>([]);
	const [dust, setDust] = createSignal<TileCell[]>([]);
	return {
		metrics: metrics,
		left: left,
		top: top,
		col: col,
		setCol: setCol,
		row: row,
		setRow: setRow,
		drawing: drawing,
		setDrawing: setDrawing,
		dust: dust,
		setDust: setDust,
		trail: Trail.start(),
		tint: tint,
		shownTint: tint,
		ink: null,
		inked: inked,
		frame: null,
		last: 0,
		at: null,
		hasVisiblePosition: false,
		look: { visible: false, shape: CursorShape.Block, blinking: false },
		focused: false,
		blinkOn: true,
		blinkTimer: null,
		lastReset: 0.0,
		burst: [],
		burstStart: 0,
		glitch: null,
		glitchOn: true,
		closed: false,
	};
}

export function cursorWidth(this c: CursorModel): float64 {
	const cellWidth = c.metrics.cellWidth();
	const at = c.at;
	if (at === null || !at.wide) { return cellWidth; }
	const shape = c.look.shapeOf(c.focused);
	return match (shape) {
		CursorShape.Block | CursorShape.BlockHollow => 2 * cellWidth,
		CursorShape.Bar | CursorShape.Underline => cellWidth,
	};
}

export function litShape(this c: CursorModel): CursorShape | null {
	const lit = c.at !== null && c.look.drawn(c.focused, c.blinkOn);
	return lit ? c.look.shapeOf(c.focused) : null;
}

export function blockInk(this c: CursorModel): CellInk | null {
	return c.litShape() === CursorShape.Block
		? { fg: CURSOR_TEXT, bg: c.tint }
		: null;
}
