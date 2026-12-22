import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { List, createList } from "../../../../../../neon/src/core/list";
import {
	Dialog,
	Held,
	Warning,
	askDialogOf,
	dialogOf,
} from "../../../../input/paste";
import {
	Pending,
	PendingKind,
	pendingOf,
	samePending,
} from "../../../../controller/pending";
import { ShownLine, dialogCols, fill } from "../../../../surface/dialog";

export interface PasteDialogModel {
	visible: Accessor<boolean>;
	cols: Accessor<int32>;
	setVisible: Setter<boolean>;
	setCols: Setter<int32>;
	confirmLabel: Accessor<string>;
	cancelLabel: Accessor<string>;
	setConfirmLabel: Setter<string>;
	setCancelLabel: Setter<string>;
	top: List<ShownLine>;
	code: List<ShownLine>;
	shown: Pending;
}

const MIN_COLS: int32 = 16;
const PREVIEW_ROWS: int32 = 8;

const PASTE_CANCEL = "Cancel (Esc)";
const PASTE_CONFIRM = "Paste anyway (Enter)";
const READ_CANCEL = "Deny (Esc)";
const READ_CONFIRM = "Allow (Ctrl+Enter)";

export function open(this typeof PasteDialogModel): PasteDialogModel {
	const [visible, setVisible] = createSignal<boolean>(false);
	const [cols, setCols] = createSignal<int32>(MIN_COLS);
	const [confirmLabel, setConfirmLabel] = createSignal<string>(PASTE_CONFIRM);
	const [cancelLabel, setCancelLabel] = createSignal<string>(PASTE_CANCEL);
	return {
		visible: visible, cols: cols, setVisible: setVisible, setCols: setCols,
		confirmLabel: confirmLabel, cancelLabel: cancelLabel,
		setConfirmLabel: setConfirmLabel, setCancelLabel: setCancelLabel,
		top: createList<ShownLine>([]), code: createList<ShownLine>([]),
		shown: { kind: PendingKind.None },
	};
}

export function showPending(
	this d: PasteDialogModel,
	pending: Pending,
	cellWidth: float64,
	viewWidth: float64,
): void {
	const cols = dialogCols(viewWidth, cellWidth);
	if (pending.kind === PendingKind.None) {
		d.shown = pending;
		d.setVisible(false);
		return;
	}
	if (samePending(d.shown, pending)) { return; }
	d.shown = pending;
	match (pending.kind) {
		PendingKind.Paste => {
			const held = pending.held;
			const dialog = dialogOf(held.warning, held.text, cols, PREVIEW_ROWS);
			d.present(dialog, cols, PASTE_CONFIRM, PASTE_CANCEL);
		},
		PendingKind.Read => {
			const dialog = askDialogOf(pending.text, cols, PREVIEW_ROWS);
			d.present(dialog, cols, READ_CONFIRM, READ_CANCEL);
		},
		PendingKind.None => { return; },
	}
}

export function invalidate(this d: PasteDialogModel): void {
	d.shown = { kind: PendingKind.None };
}

function present(
	this d: PasteDialogModel,
	dialog: Dialog,
	cols: int32,
	confirm: string,
	cancel: string,
): void {
	fill(d.top, dialog.top);
	fill(d.code, dialog.code);
	d.setCols(cols);
	d.setConfirmLabel(confirm);
	d.setCancelLabel(cancel);
	d.setVisible(true);
}

test "the card is as wide as the window leaves room for, between sixteen and eighty-eight columns" {
	assert dialogCols(960, 8.4) == 88;
	assert dialogCols(500, 8.4) == 49;
	assert dialogCols(100, 8.4) == 16;
	assert dialogCols(960, 0) == 16;
}

test "a held paste opens the view with its lines and cancelling closes it" {
	const v = PasteDialogModel.open();
	assert !v.visible();
	const held: Held = { text: "ls\ncd ..\nrm x", warning: Warning.MultiLine };
	v.showPending(pendingOf(held, null), 8.4, 960);
	flush();
	assert v.visible();
	assert v.cols() == 88;
	assert v.code.length() == 3;
	assert v.top.length() >= 3;
	assert v.top.at(0).spans[0].text == "Warning: potentially unsafe paste";
	assert v.code.at(1).spans[0].text == "cd ..";
	v.showPending(pendingOf(held, null), 8.4, 960);
	flush();
	assert v.code.length() == 3;
	const next: Held = { text: "a\nb", warning: Warning.MultiLine };
	v.showPending(pendingOf(next, null), 8.4, 400);
	flush();
	assert v.code.length() == 2;
	assert v.cols() == 37;
	v.showPending(pendingOf(null, null), 8.4, 960);
	flush();
	assert !v.visible();
}

test "a clipboard read opens the view with its own labels and closes it again" {
	const v = PasteDialogModel.open();
	v.showPending(pendingOf(null, "secret\ntoken"), 8.4, 960);
	flush();
	assert v.visible();
	assert v.top.at(0).spans[0].text == "Authorize clipboard access";
	assert v.code.length() == 2;
	assert v.confirmLabel() == "Allow (Ctrl+Enter)";
	assert v.cancelLabel() == "Deny (Esc)";
	const held: Held = { text: "a\nb", warning: Warning.MultiLine };
	v.showPending(pendingOf(held, "secret"), 8.4, 960);
	flush();
	assert v.confirmLabel() == "Paste anyway (Enter)";
	v.showPending(pendingOf(null, null), 8.4, 960);
	flush();
	assert !v.visible();
}
