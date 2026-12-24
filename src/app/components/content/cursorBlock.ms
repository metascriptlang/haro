import { Accessor } from "../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../neon/src/render/node";
import { View } from "../../../../../neon/src/components/primitives";
import { CursorBlock } from "../../../grid/lines";
import { hexOf } from "../../colorText";
import { CellMetrics } from "../ui/cellText";

export const CURSOR_RADIUS: float64 = 1.5;

// Behind the row's text, so the text and the block under it change in one
// frame.
export function BlockCursor(props: {
	block: Accessor<CursorBlock>;
	metrics: CellMetrics;
}): NeonNode {
	const m = props.metrics;
	return <View style={{
		position: "absolute",
		left: props.block().cell * m.cellWidth(),
		top: 0,
		width: props.block().cells * m.cellWidth(),
		height: m.rowHeight(),
		backgroundColor: props.block().under?.hexOf() ?? "transparent",
	}}>
		<View style={{
			flexGrow: 1,
			borderRadius: CURSOR_RADIUS,
			backgroundColor: props.block().fill.hexOf(),
		}} />
	</View>;
}
