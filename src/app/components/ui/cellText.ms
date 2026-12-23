import { Accessor } from "../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../neon/src/render/node";
import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { GridText } from "../../../../../neon/src/components/areaPrimitives";

import { CellMetrics } from "../../../surface/contract";

export { CellMetrics } from "../../../surface/contract";

export function CellText(props: {
	metrics: CellMetrics;
	spans: Accessor<TextSpan[]>;
	widths: Accessor<uint8[]>;
}): NeonNode {
	return <GridText
		style={{
			fontSize: props.metrics.fontSize(),
			fontFamily: props.metrics.fontFamily(),
			fontSizeAdjust: "ic-width from-font",
			height: props.metrics.rowHeight(),
		}}
		cellWidth={props.metrics.cellWidth()}
		cellWidths={props.widths()}
		spans={props.spans()}
	/>;
}
