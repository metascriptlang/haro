import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import {
	ClosePrompt,
	Line,
	Tone,
	dialogCols,
	visible,
	wrap,
} from "../../../../surface/surface";

export enum Closing {
	Pane,
	Tab,
	Window,
}

export struct CloseAsk {
	what: Closing;
	program: string;
	count: int32;
}

export function closeNeedsConfirm(
	foregroundIsShell: boolean,
	confirmClose: boolean,
): boolean {
	return confirmClose && !foregroundIsShell;
}

function titleOf(program: string): string {
	return `${program == "" ? "A program" : program} is still running`;
}

function bodyOf(what: Closing, count: int32): string {
	return match (what) {
		Closing.Pane => "Close this pane and end it?",
		Closing.Tab when count > 1 => `Close this tab and its ${count} panes?`,
		Closing.Tab => "Close this tab and end it?",
		Closing.Window when count > 1 => `Close the window and its ${count} panes?`,
		Closing.Window => "Close the window and end it?",
	};
}

export function closeLines(ask: CloseAsk, cols: int32): Vec<Line> {
	let lines: Vec<Line> = [
		{ text: visible(titleOf(ask.program), cols), tone: Tone.Title },
	];
	for (const row of wrap(bodyOf(ask.what, ask.count), cols)) {
		lines.push({ text: row, tone: Tone.Body });
	}
	return lines;
}

export interface ConfirmModel {
	visible: Accessor<boolean>;
	setVisible: Setter<boolean>;
	cols: Accessor<int32>;
	setCols: Setter<int32>;
	lines: Accessor<Line[]>;
	setLines: Setter<Line[]>;
}

export function open(this typeof ConfirmModel): ConfirmModel {
	const [shown, setShown] = createSignal<boolean>(false);
	const [cols, setCols] = createSignal<int32>(dialogCols(0, 0));
	const [lines, setLines] = createSignal<Line[]>([]);
	return {
		visible: shown, setVisible: setShown, cols: cols, setCols: setCols,
		lines: lines, setLines: setLines,
	};
}

export function ask(
	this c: ConfirmModel,
	what: CloseAsk,
	cellWidth: float64,
	viewWidth: float64,
): void {
	const cols = dialogCols(viewWidth, cellWidth);
	c.setLines([...closeLines(what, cols)]);
	c.setCols(cols);
	c.setVisible(true);
}

export function dismiss(this c: ConfirmModel): void {
	c.setVisible(false);
}

export function closePrompt(this c: ConfirmModel): ClosePrompt {
	return {
		visible: c.visible(), cols: c.cols(),
		lines: c.lines().map((line: Line): Line => ({ ...line })),
	};
}

test "a close asks only when confirmation is on and the shell is not in the foreground" {
	assert closeNeedsConfirm(false, true);
	assert !closeNeedsConfirm(true, true);
	assert !closeNeedsConfirm(false, false);
	assert !closeNeedsConfirm(true, false);
}

test "the dialog names the running program and what closing ends" {
	const pane = closeLines({ what: Closing.Pane, program: "vim", count: 1 }, 40);
	assert pane.length == 2;
	assert pane[0] ==
		({ text: "vim is still running", tone: Tone.Title } as Line);
	assert pane[1] ==
		({ text: "Close this pane and end it?", tone: Tone.Body } as Line);
	const tab = closeLines({ what: Closing.Tab, program: "htop", count: 3 }, 40);
	assert tab[1].text == "Close this tab and its 3 panes?";
	const lone = closeLines({ what: Closing.Tab, program: "a", count: 1 }, 40);
	assert lone[1].text == "Close this tab and end it?";
	const window = closeLines(
		{ what: Closing.Window, program: "", count: 1 },
		40,
	);
	assert window[0].text == "A program is still running";
	assert window[1].text == "Close the window and end it?";
	const split = closeLines(
		{ what: Closing.Window, program: "a", count: 2 },
		40,
	);
	assert split[1].text == "Close the window and its 2 panes?";
}

test "a long program name is cut and the question wraps at the dialog's width" {
	const lines = closeLines(
		{ what: Closing.Window, program: "a-very-long-program-name", count: 12 },
		16,
	);
	assert lines[0].text.length <= 16;
	assert lines.length == 4;
	assert lines[1].text == "Close the window";
	assert lines[2].text == "and its 12";
	assert lines[3].text == "panes?";
}

test "asking shows the lines at the window's width and dismissing hides them" {
	const c = ConfirmModel.open();
	assert !c.visible();
	c.ask({ what: Closing.Pane, program: "vim", count: 1 }, 8.4, 960);
	flush();
	assert c.visible();
	assert c.cols() == 88;
	assert c.lines().length == 2;
	assert c.lines()[0].text == "vim is still running";
	c.ask({ what: Closing.Tab, program: "top", count: 2 }, 8.4, 400);
	flush();
	assert c.cols() == 37;
	assert c.lines()[1].text == "Close this tab and its 2 panes?";
	c.dismiss();
	flush();
	assert !c.visible();
}
