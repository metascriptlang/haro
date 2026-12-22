import { Accessor } from "../../../../../../neon/src/core/signal";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind,
	CellText,
	HaroSurface,
	HostPane,
	NOTICE_BACKGROUND,
	NOTICE_PADDING,
	NOTICE_RADIUS,
	NOTICE_STYLE,
	NoticeView,
} from "../../../../surface/surface";

export function Notice(props: { haro: HaroSurface; pane: HostPane }): NeonNode {
	const h = props.haro;
	const n = (): NoticeView | null => h.notice(props.pane);
	const row = (item: Accessor<string>): NeonNode =>
		<CellText metrics={h.metrics}
			spans={[{ text: item(), style: NOTICE_STYLE }]} widths={[]} />;
	return <Show when={n()?.shown ?? false}>
		<View
			style={{
				position: "absolute",
				left: 0,
				right: 0,
				top: 0,
				padding: NOTICE_PADDING,
				backgroundColor: NOTICE_BACKGROUND,
				borderRadius: NOTICE_RADIUS,
			}}
			onPointerDown={(e: NeonEvent): void => {
				h.run({ kind: AppCommandKind.DismissNotice, pane: props.pane });
			}}>
			<For each={n()?.rows ?? []} keyed={false}>{row}</For>
		</View>
	</Show>;
}
