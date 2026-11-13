import { Accessor, untrack } from "../../../../../../neon/src/core/signal";
import { For, Repeat, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { View } from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, Axis, Box, CellMetrics, CellText, DividerStyle,
	FrameLayoutView, FrameLine, FrameLook, FramePane, HaroSurface,
	HostId, HostPane, PaneId, Segment, TitleSpot, dragStep, lineBox, paneBox,
} from "../../../../surface/surface";
export { FrameLook, DEFAULT_FRAME_LOOK } from "../../../../surface/surface";

const LINE_PIXELS: float64 = 1;
const LINE_GRAB_PIXELS: float64 = 7;

export interface PaneFrameProps {
	haro: HaroSurface;
	pane: (at: HostPane) => NeonNode;
}

interface Drag {
	line: FrameLine | null;
	host: HostId;
	origin: float64;
}

function colourOf(look: FrameLook, focused: boolean): string {
	return focused ? look.focusedDivider : look.divider;
}

function cellBox(s: Segment, cellWidth: float64, rowHeight: float64): Box {
	const vertical = s.axis == Axis.SideBySide;
	return {
		left: s.x * cellWidth,
		top: s.y * rowHeight,
		width: vertical ? cellWidth : s.length * cellWidth,
		height: vertical ? s.length * rowHeight : rowHeight,
	};
}

function segmentBox(s: Segment, f: FrameLayoutView, look: FrameLook, m: CellMetrics): Box {
	if (look.style == DividerStyle.Cell) { return cellBox(s, m.cellWidth(), m.rowHeight()); }
	return lineBox(s, f.divider, m.cellWidth(), m.rowHeight(), LINE_GRAB_PIXELS);
}

function grabbed(this d: Drag, h: HaroSurface, s: Segment, e: NeonEvent): void {
	const f = h.frame();
	const box = segmentBox(s, f.layout, f.look, h.metrics);
	const vertical = s.axis == Axis.SideBySide;
	d.origin = vertical
		? e.x - e.locationX - box.left
		: e.y - e.locationY - box.top;
	d.line = f.layout.lines[s.line];
	d.host = f.host;
}

function dragged(this d: Drag, h: HaroSurface, e: NeonEvent): void {
	const held = d.line;
	if (held === null) { return; }
	const f = h.frame();
	if (!e.pressed || f.host != d.host) { d.line = null; return; }
	let line: FrameLine | null = null;
	for (const candidate of f.layout.lines) {
		if (candidate.before == held.before && candidate.axis == held.axis) {
			line = candidate;
			break;
		}
	}
	if (line === null) { d.line = null; return; }
	const vertical = line.axis == Axis.SideBySide;
	const cell = vertical ? h.metrics.cellWidth() : h.metrics.rowHeight();
	if (cell <= 0) { return; }
	const at = vertical ? e.x : e.y;
	const by = line.dragStep((at - d.origin) / cell, f.layout.divider);
	if (by != 0) {
		h.run({ kind: AppCommandKind.MoveDivider, host: f.host, pane: line.before, axis: line.axis, by: by });
	}
}

function CellSegment(props: {
	segment: Accessor<Segment>;
	metrics: CellMetrics;
	colour: Accessor<string>;
}): NeonNode {
	const s = props.segment;
	return <Show
		when={s().axis == Axis.SideBySide}
		fallback={<CellText
			metrics={props.metrics}
			spans={[{ text: s().glyphs, style: { color: props.colour() } }]}
			widths={[]}
		/>}>
		<Repeat count={s().length}>
			{(i: number): NeonNode => <CellText
				metrics={props.metrics}
				spans={[{
					text: s().glyphs.charAt(i as int32),
					style: { color: props.colour() },
				}]}
				widths={[]}
			/>}
		</Repeat>
	</Show>;
}

function LineSegment(props: {
	segment: Accessor<Segment>;
	colour: Accessor<string>;
}): NeonNode {
	const vertical = (): boolean => props.segment().axis == Axis.SideBySide;
	const offset = (LINE_GRAB_PIXELS - LINE_PIXELS) / 2;
	return <View
		style={{
			position: "absolute",
			left: vertical() ? offset : 0,
			top: vertical() ? 0 : offset,
			width: vertical() ? LINE_PIXELS : "100%",
			height: vertical() ? "100%" : LINE_PIXELS,
			backgroundColor: props.colour(),
		}}
	/>;
}

function Title(props: { spot: Accessor<TitleSpot>; haro: HaroSurface }): NeonNode {
	const t = props.spot;
	const h = props.haro;
	const m = h.metrics;
	return <View
		style={{
			position: "absolute",
			left: t().x * m.cellWidth(),
			top: t().y * m.rowHeight(),
			pointerEvents: "box-only",
		}}
		onPointerDown={(e: NeonEvent): void => {
			h.run({ kind: AppCommandKind.FocusPane, pane: { host: h.frame().host, pane: t().pane } });
		}}>
		<CellText
			metrics={m}
			spans={[{ text: t().text, style: { color: colourOf(h.frame().look, t().focused) } }]}
			widths={[]}
		/>
	</View>;
}

export function PaneFrame(props: PaneFrameProps): NeonNode {
	const h = props.haro;
	const m = h.metrics;
	const frame = (): FrameLayoutView => h.frame().layout;
	const look = (): FrameLook => h.frame().look;
	const drag: Drag = { line: null, host: 0 as HostId, origin: 0 };
	const paneView = (item: Accessor<FramePane>): NeonNode => {
		const at = untrack((): HostPane => ({ host: h.frame().host, pane: item().id }));
		const box = (): Box => {
			const f = frame();
			return paneBox(item().rect, f.cols, f.rows, m.cellWidth(), m.rowHeight(), look().gapPixels);
		};
		return <View
			style={{
				position: "absolute",
				left: box().left,
				top: box().top,
				width: box().width,
				height: box().height,
				overflow: "visible",
			}}
			onPointerDown={(e: NeonEvent): void => {
				if (at.pane != frame().focused) { h.run({ kind: AppCommandKind.FocusPane, pane: at }); }
			}}>
			<View style={{ position: "absolute", left: 0, top: 0,
				right: 0, bottom: 0, overflow: "hidden" }}>
				{props.pane(at)}
			</View>
			<Show when={frame().divider > 0}>
				<View style={{
					position: "absolute", left: -1, top: -1,
					right: -1, bottom: -1, borderWidth: 1, borderRadius: 4,
					borderColor: colourOf(look(), at.pane == frame().focused),
					pointerEvents: "none",
				}} />
			</Show>
		</View>;
	};
	const segmentView = (item: Accessor<Segment>, index: number): NeonNode => {
		const box = (): Box => segmentBox(item(), frame(), look(), m);
		const colour = (): string => colourOf(look(), item().focused);
		return <View
			style={{
				position: "absolute",
				left: box().left,
				top: box().top,
				width: box().width,
				height: box().height,
				pointerEvents: "box-only",
			}}
			onPointerDown={(e: NeonEvent): void => { drag.grabbed(h, item(), e); }}>
			<Show when={look().style == DividerStyle.Cell}
				fallback={<LineSegment segment={item()} colour={colour()} />}>
				<CellSegment segment={item()} metrics={m} colour={colour()} />
			</Show>
		</View>;
	};
	return <View
		style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
		onPointerMove={(e: NeonEvent): void => { drag.dragged(h, e); }}
		onPointerUp={(e: NeonEvent): void => { drag.line = null; }}>
		<View
			style={{
				position: "absolute",
				left: h.frame().inset,
				top: h.frame().inset,
				right: h.frame().inset,
				bottom: h.frame().inset,
			}}>
			<For each={frame().panes} keyed={(p: FramePane): string => `${h.frame().host as int32}:${p.id as int32}`}>
				{paneView}
			</For>
			<For each={frame().segments} keyed={false}>{segmentView}</For>
			<For each={frame().titles} keyed={false}>
				{(item: Accessor<TitleSpot>, index: number): NeonNode => <Title spot={item()} haro={h} />}
			</For>
		</View>
	</View>;
}
