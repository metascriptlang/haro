import { accessor } from "../../../../../neon/src/core/signal";
import { CellInk } from "../../../grid/lines";
import { CursorLook, Rgb } from "../../../vt/vt";
import { CellMetrics } from "../ui/cellText";
import { CursorModel, open } from "./cursorModel";

export const RED: Rgb = { r: 255, g: 0, b: 0 };

const PADDING = 4;

const METRICS: CellMetrics = {
	fontSize: accessor((): number => 16),
	fontFamily: accessor((): string => ""),
	cellWidth: accessor((): number => 10),
	rowHeight: accessor((): number => 20),
};

export function cursorFor(look: CursorLook): CursorModel {
	const c = CursorModel.open(
		METRICS,
		accessor((): number => PADDING),
		accessor((): number => PADDING),
		RED,
		(ink: CellInk | null): void => {},
	);
	c.at = { x: 3, y: 2, wide: false };
	c.look = look;
	c.focused = true;
	return c;
}
