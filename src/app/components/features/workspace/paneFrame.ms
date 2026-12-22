import {
	Accessor, createSignal, untrack,
} from "../../../../../../neon/src/core/signal";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import {
	Pressable, View,
} from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, Box, CARD_RADIUS, FrameLayoutView, FrameLook, FramePane,
	HaroSurface, HostId, HostPane, Segment, CHROME_BORDER, paneBox,
} from "../../../../surface/surface";
import { DividerDrag, DividerHandle, dragged } from "./dividerDrag";
import { grabbable, paneHeaderHeight } from "./paneGeometry";
import { PaneHeader } from "./paneHeader";
export { FrameLook, DEFAULT_FRAME_LOOK } from "../../../../surface/surface";

const LINE_PIXELS: float64 = 1;

type PaneContent = (at: HostPane) => NeonNode;
type PaneContextMenu = (at: HostPane, x: number, y: number) => void;
type HeaderContent = (at: HostPane, stock: () => NeonNode) => NeonNode;

function HeaderBar(props: {
	height: Accessor<float64>;
	background: Accessor<string>;
	onHover: (hovered: boolean) => void;
	children: NeonNode;
}): NeonNode {
	return <Pressable style={{ position: "absolute", left: 0, right: 0,
		top: 0, height: props.height(), paddingLeft: 8,
		flexDirection: "row", alignItems: "center", overflow: "hidden",
		backgroundColor: props.background() }}
		onHoverIn={(e: NeonEvent): void => { props.onHover(true); }}
		onHoverOut={(e: NeonEvent): void => { props.onHover(false); }}>
		{props.children}
		<View style={{ position: "absolute", left: 0, right: 0, bottom: 0,
			height: LINE_PIXELS, backgroundColor: CHROME_BORDER }} />
	</Pressable>;
}

function CardBorder(props: { colour: Accessor<string> }): NeonNode {
	return <View style={{
		position: "absolute", left: 0, top: 0, right: 0, bottom: 0,
		borderWidth: 1, borderRadius: CARD_RADIUS,
		borderColor: props.colour(), pointerEvents: "none",
	}} />;
}

function PaneCard(props: {
	haro: HaroSurface;
	item: Accessor<FramePane>;
	content: PaneContent;
	contextMenu?: PaneContextMenu;
	header?: HeaderContent;
}): NeonNode {
	const h = props.haro;
	const m = h.metrics;
	const at = untrack((): HostPane => ({
		host: h.frame().host, pane: props.item().id,
	}));
	const [hovered, setHovered] = createSignal<boolean>(false);
	const layout = (): FrameLayoutView => h.frame().layout;
	const look = (): FrameLook => h.frame().look;
	const headerHeight = (): float64 => paneHeaderHeight(h.frame(), m);
	const box = (): Box => {
		const f = layout();
		return paneBox(props.item().rect, f.cols, f.rows, m.cellWidth(),
			m.rowHeight(), look().gapPixels);
	};
	const stock = (): NeonNode =>
		<PaneHeader haro={h} at={at} hovered={hovered} />;
	return <View
		style={{
			position: "absolute",
			left: box().left,
			top: box().top - headerHeight(),
			width: box().width,
			height: box().height + headerHeight(),
			overflow: "visible",
		}}
		onPointerDown={(e: NeonEvent): void => {
			if (e.button != 2 && at.pane != layout().focused) {
				h.run({ kind: AppCommandKind.FocusPane, pane: at });
			}
		}}
		onPointerUp={(e: NeonEvent): void => {
			if (e.button != 2 || props.contextMenu === null) { return; }
			e.stopPropagation();
			props.contextMenu?.(at, e.x, e.y);
		}}>
		<View style={{ position: "absolute", left: 0, top: 0,
			right: 0, bottom: 0, borderRadius: CARD_RADIUS,
			overflow: "hidden" }}>
			<Show when={headerHeight() > 0}>
				<HeaderBar height={headerHeight()} background={h.paneBackground(at)}
					onHover={(over: boolean): void => { setHovered(over); }}>
					{props.header ? props.header(at, stock) : stock()}
				</HeaderBar>
			</Show>
			<View style={{ position: "absolute", left: 0, top: headerHeight(),
				right: 0, bottom: 0, overflow: "hidden" }}>
				{props.content(at)}
			</View>
		</View>
		<Show when={layout().divider.cols > 0}>
			<CardBorder colour={at.pane == layout().focused
				? look().focusedDivider : look().divider} />
		</Show>
	</View>;
}

export function PaneFrame(props: {
	haro: HaroSurface;
	pane: PaneContent;
	remainderAtLeft?: () => boolean;
	contextMenu?: PaneContextMenu;
	header?: HeaderContent;
}): NeonNode {
	const h = props.haro;
	const m = h.metrics;
	const layout = (): FrameLayoutView => h.frame().layout;
	const inset = (): float64 => h.frame().inset;
	const drag: DividerDrag = { line: null, host: 0 as HostId, origin: 0 };
	const atLeft = (): boolean => props.remainderAtLeft?.() ?? false;
	const paneKey = (p: FramePane): string =>
		`${h.frame().host as int32}:${p.id as int32}`;
	const handles = (): Segment[] => layout().segments
		.filter((s: Segment): boolean => grabbable(s, h.frame()));
	return <View
		style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
		onPointerMove={(e: NeonEvent): void => { drag.dragged(h, e); }}
		onPointerUp={(e: NeonEvent): void => { drag.line = null; }}>
		<View
			style={{
				position: "absolute",
				left: atLeft() ? null : inset(),
				right: atLeft() ? inset() : null,
				bottom: inset(),
				width: layout().cols * m.cellWidth(),
				height: layout().rows * m.rowHeight(),
			}}>
			<For each={layout().panes} keyed={paneKey}>
				{(item: Accessor<FramePane>): NeonNode =>
					<PaneCard haro={h} item={item} content={props.pane}
						contextMenu={props.contextMenu} header={props.header} />}
			</For>
			<For each={handles()} keyed={false}>
				{(item: Accessor<Segment>): NeonNode =>
					<DividerHandle haro={h} segment={item} drag={drag} />}
			</For>
		</View>
	</View>;
}
