import { Config } from "../config/config";
import { CellInk } from "../grid/lines";
import { Action, Keybind } from "../input/bindings";
import { KeyEvent, OptionAsAlt } from "../keys/keys";
import { Link } from "../screen/linksGrid";
import { SelectRequest } from "../select/select";
import { Rgb } from "../vt/vt";
import { Direction } from "../workspace/workspace";
import { Asks, Hit } from "./controls";
import { Mark } from "./mark";
import { MouseButton } from "./mouseButton";
import { Pending } from "./pending";
import { Annotation, Decoration, FrameRows } from "./rows";
import { Output } from "./tee";
import { TermError } from "./term";
import { Frame } from "./termFrame";

export struct Settings {
	foreground: Rgb;
	background: Rgb;
	palette: Vec<Rgb>;
	scrollback: int64;
	keybinds: Vec<Keybind>;
	optionAsAlt: OptionAsAlt;
	copyOnSelect: boolean;
}

export function settingsOf(this c: Config): Settings {
	return {
		foreground: c.foreground,
		background: c.background,
		palette: c.palette,
		scrollback: c.scrollback,
		keybinds: c.keybinds,
		optionAsAlt: c.optionAsAlt,
		copyOnSelect: c.copyOnSelect,
	};
}

export enum Where {
	Settings,
	Fit,
	Font,
	Key,
	Text,
	Typed,
	Focus,
	Press,
	Move,
	Release,
	Wheel,
	Autoscroll,
	CloseKey,
	Paste,
	Clipboard,
	Output,
	Selection,
	Cursor,
	Action,
}

export function label(this w: Where): string {
	return match (w) {
		Where.Settings => "settings",
		Where.Fit => "fit",
		Where.Font => "font",
		Where.Key => "key",
		Where.Text => "text",
		Where.Typed => "typed",
		Where.Focus => "focus",
		Where.Press => "press",
		Where.Move => "move",
		Where.Release => "release",
		Where.Wheel => "wheel",
		Where.Autoscroll => "autoscroll",
		Where.CloseKey => "close key",
		Where.Paste => "paste",
		Where.Clipboard => "clipboard",
		Where.Output => "output",
		Where.Selection => "selection",
		Where.Cursor => "cursor",
		Where.Action => "action",
	};
}

export struct Failure {
	where: Where;
	error: TermError;
	started: boolean;
}

export struct Exit {
	code: int32;
	signal: int32;
	abnormal: boolean;
}

export struct IoFrame {
	frame: Frame | null;
	asks: Asks;
	pending: Pending;
	exit: Exit | null;
	autoscroll: boolean;
	again: boolean;
	started: boolean;
	failures: Vec<Failure>;
	keyAt: float64;
	marks: Vec<Mark>;
	hover: Link | null;
	hoverChanged: boolean;
	compressAfterMs: number | null;
}

export struct Drained {
	output: Vec<Output>;
	more: boolean;
	exit: Exit | null;
	failures: Vec<Failure>;
}

export interface IoPort {
	configure: (settings: Settings) => void;
	fit: (cols: int32, rows: int32, cellWidth: int32, cellHeight: int32) => void;
	settleSize: () => void;
	drain: () => void;
	key: (k: KeyEvent, time: float64) => void;
	keyReleased: (k: KeyEvent) => void;
	text: (typed: string, time: float64) => void;
	focus: (gained: boolean) => void;
	press: (button: MouseButton, h: Hit, time: float64) => void;
	move: (h: Hit, pressed: boolean) => void;
	release: (button: MouseButton, h: Hit) => void;
	wheel: (notches: float64, h: Hit) => void;
	autoscroll: () => void;
	act: (action: Action, text: string) => void;
	select: (request: SelectRequest) => void;
	openSides: (open: BitSet<Direction>) => void;
	closeKey: () => void;
	closeWindow: () => void;
	confirmDialog: () => void;
	cancelDialog: () => void;
	pasted: (clipboard: string) => void;
	dropped: (paths: string[]) => void;
	decorate: (d: Decoration) => void;
	undecorate: (id: int32) => void;
	annotate: (a: Annotation) => void;
	unannotate: (id: int32) => void;
	compress: (
		done: (nextMs: number | null) => void,
		failed: (error: string) => void,
	) => void;
	frame: (
		done: (got: IoFrame) => void,
		failed: (error: string) => void,
	) => void;
	relight: (
		ink: CellInk | null,
		done: (rows: FrameRows) => void,
		failed: (error: string) => void,
	) => void;
}
