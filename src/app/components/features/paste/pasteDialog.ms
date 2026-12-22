import { Accessor } from "../../../../../../neon/src/core/signal";
import { ForList, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	DIALOG_BORDER,
	DIALOG_CARD,
	DIALOG_GAP,
	DIALOG_PADDING,
	DIALOG_RADIUS,
	DIALOG_SHADOW,
	DIALOG_WELL,
	DIALOG_WELL_PADDING,
	PRIMARY_BUTTON,
} from "../../../theme";
import { ShownLine } from "../../../../surface/dialog";
import { ModalLayer } from "../../layout/modalLayer";
import { CellMetrics, CellText } from "../../ui/cellText";
import { DialogActions, dialogWidth } from "../../ui/dialogCard";
import { PasteDialogModel } from "./pasteDialogModel";

export function PasteDialog(props: {
	model: PasteDialogModel;
	metrics: CellMetrics;
	onConfirm: () => void;
	onCancel: () => void;
}): NeonNode {
	const d = props.model;
	const line = (item: Accessor<ShownLine>): NeonNode =>
		<CellText metrics={props.metrics} spans={item().spans} widths={[]} />;
	return <Show when={d.visible()}>
		<ModalLayer>
			<View style={{
				backgroundColor: DIALOG_CARD, padding: DIALOG_PADDING,
				gap: DIALOG_GAP, width: dialogWidth(d.cols(), props.metrics),
				borderWidth: 1, borderColor: DIALOG_BORDER,
				borderRadius: DIALOG_RADIUS, boxShadow: DIALOG_SHADOW,
			}}>
				<ForList each={d.top}>{line}</ForList>
				<Show when={d.code.length() > 0}>
					<View style={{
						backgroundColor: DIALOG_WELL, padding: DIALOG_WELL_PADDING,
						borderWidth: 1, borderColor: DIALOG_BORDER,
						borderRadius: DIALOG_RADIUS,
					}}>
						<ForList each={d.code}>{line}</ForList>
					</View>
				</Show>
				<DialogActions cancel={d.cancelLabel()} confirm={d.confirmLabel()}
					buttonRadius={PRIMARY_BUTTON.radius} metrics={props.metrics}
					onCancel={props.onCancel} onConfirm={props.onConfirm} />
			</View>
		</ModalLayer>
	</Show>;
}
