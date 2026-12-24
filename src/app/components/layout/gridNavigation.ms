import { PixelRatio } from "../../../../../neon/src/api/pixelRatio";
import { View } from "../../../../../neon/src/components/primitives";
import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { NeonNode } from "../../../../../neon/src/render/node";

export function GridNavigation(props: {
	bar: () => NeonNode;
	body: () => NeonNode;
	corner?: () => NeonNode;
	reserved: Accessor<float64>;
	paneInset?: () => float64;
	rowHeight: Accessor<float64>;
}): NeonNode {
	const [total, setTotal] = createSignal<float64>(0);
	const [bar, setBar] = createSignal<float64>(0);
	const inset = (): float64 => props.paneInset?.() ?? 0;
	const sparePixels = (): int32 => {
		const ratio = PixelRatio.get();
		const row = Math.round(props.rowHeight() * ratio) as int32;
		const room = Math.round((total() - bar() - props.reserved() - inset()) * ratio) as int32;
		return row > 0 && room >= row ? room % row : 0;
	};
	const side = (): float64 => (sparePixels() / 2) / PixelRatio.get();
	return <View style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0,
		flexDirection: "column", paddingBottom: (sparePixels() % 2) / PixelRatio.get() }}
		onLayout={(e: NeonEvent): void => { setTotal(e.height); }}>
		<View style={{ flexShrink: 0, paddingTop: inset() + side(), paddingBottom: side() }}>
			<View style={{ flexShrink: 0 }}
				onLayout={(e: NeonEvent): void => { setBar(e.height); }}>
				{props.bar()}
			</View>
			<View style={{ position: "absolute", top: 0, left: 0, right: 0,
				flexDirection: "row", justifyContent: "flex-end",
				pointerEvents: "box-none" }}>
				{props.corner?.()}
			</View>
		</View>
		{props.body()}
	</View>;
}
