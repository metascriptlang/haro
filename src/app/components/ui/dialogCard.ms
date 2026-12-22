import { Accessor } from "../../../../../neon/src/core/signal";
import { onSettled } from "../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../neon/src/core/types";
import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import {
	View,
	ViewHandle,
} from "../../../../../neon/src/components/primitives";
import { CellMetrics } from "../../../surface/contract";
import {
	DIALOG_BORDER,
	DIALOG_CARD,
	DIALOG_GAP,
	DIALOG_PADDING,
	PRIMARY_BUTTON,
	SECONDARY_BUTTON,
} from "../../theme";
import { Button } from "./button";

const BORDER_WIDTH: float64 = 1;

export function dialogWidth(cols: int32, metrics: CellMetrics): float64 {
	return (cols as float64) * metrics.cellWidth() +
		2 * (DIALOG_PADDING + BORDER_WIDTH);
}

export function DialogCard(props: {
	cols: Accessor<int32>;
	metrics: CellMetrics;
	onKeyDown: (e: NeonEvent) => void;
	children: NeonNode;
}): NeonNode {
	return <View
		style={{
			backgroundColor: DIALOG_CARD, padding: DIALOG_PADDING,
			gap: DIALOG_GAP, width: dialogWidth(props.cols(), props.metrics),
			borderWidth: BORDER_WIDTH, borderColor: DIALOG_BORDER,
		}}
		focusable
		ref={(handle: ViewHandle): void => {
			onSettled((): Cleanup | null => { handle.focus(); return null; });
		}}
		onKeyDown={props.onKeyDown}>
		{props.children}
	</View>;
}

export function DialogActions(props: {
	cancel: Accessor<string>;
	confirm: Accessor<string>;
	buttonRadius: float64;
	metrics: CellMetrics;
	onCancel: () => void;
	onConfirm: () => void;
}): NeonNode {
	return <View style={{ flexDirection: "row", justifyContent: "flex-end",
		gap: DIALOG_GAP }}>
		<Button look={{ ...SECONDARY_BUTTON, radius: props.buttonRadius }}
			label={props.cancel()} metrics={props.metrics}
			onPress={props.onCancel} />
		<Button look={{ ...PRIMARY_BUTTON, radius: props.buttonRadius }}
			label={props.confirm()} metrics={props.metrics}
			onPress={props.onConfirm} />
	</View>;
}
