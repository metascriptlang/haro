import { List } from "../../../neon/src/core/list";
import { HostId } from "../workspace/hosted";
import { TabId } from "../workspace/tree";
import { TextSpan } from "../../../neon/src/render/hostTypes";
import { Style } from "../../../neon/src/render/style";
import { Line, Tone } from "../input/paste";
import { BODY_STYLE, DIM_STYLE, DIALOG_PADDING, TITLE_STYLE } from "../app/theme";

export struct ShownLine {
	spans: TextSpan[];
}

export const CLOSE_CANCEL = "Cancel (Esc)";
export const CLOSE_CONFIRM = "Close (Enter)";

export function dialogCols(viewWidth: float64, cellWidth: float64): int32 {
	if (cellWidth <= 0) { return 16; }
	const room = viewWidth - 48 - 2 * DIALOG_PADDING - 2;
	const fit = Math.floor(room / cellWidth) as int32;
	return Math.max(16, Math.min(fit, 88));
}

function styleOf(tone: Tone): Style {
	return match (tone) {
		Tone.Title => TITLE_STYLE,
		Tone.Dim => DIM_STYLE,
		_ => BODY_STYLE,
	};
}

export function spansOf(line: Line): TextSpan[] {
	return [{ text: line.text, style: styleOf(line.tone) }];
}

export function fill(list: List<ShownLine>, lines: Readonly<Span<Line>>): void {
	while (list.length() > 0) { list.remove(list.length() - 1); }
	for (const line of lines) {
		list.push({ spans: spansOf(line) });
	}
}

export enum HostAsk {
	Closed,
	Pick,
	Add,
	Forget,
}

export struct HostChoice {
	id: int32;
	label: string;
	state: string;
}

export struct HostDialogView {
	ask: HostAsk;
	choices: HostChoice[];
	picked: int32;
	error: string;
	label: string;
	address: string;
}

export struct TabRenameView {
	host: HostId;
	tab: TabId;
	title: string;
}

export struct ClosePrompt {
	visible: boolean;
	cols: int32;
	lines: Line[];
}

export struct NoticeView {
	shown: boolean;
	rows: string[];
}

export struct OverlayAt {
	x: float64;
	y: float64;
}

export struct OverlayRequest {
	view: string;
	input: string;
	kind: string;
	modal: boolean;
	framed: boolean;
	width: float64;
	height: float64;
	at: OverlayAt | null;
}

export struct ToastProps {
	id: string;
	title: string;
	body: string;
}
