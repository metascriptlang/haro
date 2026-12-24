import { Accessor } from "../../../../../../neon/src/core/signal";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { ForList, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { TextClient } from "../../../../../../neon/src/components/areaPrimitives";
import { View, ViewHandle } from "../../../../../../neon/src/components/primitives";
import { RowSlot } from "../../../frame";
import { CellMetrics, CellText } from "../../ui/cellText";
import { BlockCursor } from "../../content/cursorBlock";
import { Preedit } from "../../content/preedit";
import {
	committed,
	dragged,
	droppedFiles,
	focusChanged,
	keyed,
	keyReleased,
	pressed,
	released,
	wheeled,
} from "./paneEvents";
import { laidOut } from "./paneLayout";
import { PaneModel } from "./paneModel";

function TerminalRow(props: {
	slot: Accessor<RowSlot>;
	metrics: CellMetrics;
}): NeonNode {
	return <View
		style={{
			flexDirection: "row",
			height: props.metrics.rowHeight(),
			overflow: "hidden",
		}}>
		<Show when={props.slot().line.block !== null}>
			<BlockCursor metrics={props.metrics}
				block={props.slot().line.block!} />
		</Show>
		<View style={{ position: "absolute", left: 0, top: 0 }}>
			<CellText
				metrics={props.metrics}
				spans={props.slot().spans}
				widths={props.slot().line.widths.slice()}
			/>
		</View>
	</View>;
}

export function TerminalPane(props: {
	model: PaneModel;
	focused: Accessor<boolean>;
}): NeonNode {
	const m = props.model;
	const metrics = m.metrics;
	let mine: ViewHandle | null = null;
	onCleanup((): void => {
		if (m.grid === mine) { m.grid = null; }
	});
	return <TextClient
		style={{
			flexGrow: 1,
			flexShrink: 1,
			flexBasis: 0,
			backgroundColor: m.background(),
			pointerEvents: "box-only",
			cursor: "text",
		}}
		focusable
		ref={(h: ViewHandle): void => {
			mine = h;
			m.grid = h;
			if (props.focused()) { h.focus(); }
		}}
		imeRect={{
			x: m.cursor.col() * metrics.cellWidth(),
			y: m.cursor.row() * metrics.rowHeight(),
			width: metrics.cellWidth(),
			height: metrics.rowHeight(),
		}}
		onKeyDown={(e: NeonEvent): void => { m.keyed(e); }}
		onKeyUp={(e: NeonEvent): void => { m.keyReleased(e); }}
		onTextInput={(e: NeonEvent): void => { m.committed(e); }}
		onPreedit={(e: NeonEvent): void => { m.preedit.setText(e.text); }}
		onPointerDown={(e: NeonEvent): void => { if (e.button != 2) { m.pressed(e); } }}
		onPointerMove={(e: NeonEvent): void => { if (e.button != 2) { m.dragged(e); } }}
		onPointerUp={(e: NeonEvent): void => { if (e.button != 2) { m.released(e); } }}
		onFocus={(e: NeonEvent): void => { m.focusChanged(true); }}
		onBlur={(e: NeonEvent): void => { m.focusChanged(false); }}
		onWheel={(e: NeonEvent): void => { m.wheeled(e); }}
		onDrop={(e: NeonEvent): void => { m.droppedFiles(e); }}>
		<View
			style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
			onLayout={(e: NeonEvent): void => { m.laidOut(e); }}>
			<ForList each={m.view.grid}>
				{(slot: Accessor<RowSlot>): NeonNode =>
					<TerminalRow slot={slot} metrics={metrics} />}
			</ForList>
			<Preedit
				model={m.preedit}
				metrics={metrics}
				col={m.cursor.col()}
				row={m.cursor.row()}
				background={m.background()}
				foreground={m.foreground()}
			/>
		</View>
	</TextClient>;
}
