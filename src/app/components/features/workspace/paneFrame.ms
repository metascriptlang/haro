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
	AgentIcon, AgentStatus, AppCommand, AppCommandKind, Axis, Box, CARD_RADIUS,
	CellMetrics, ChromeClippedTitle, ChromeIcon, ChromeSmallIcon, DividerStyle,
	FrameLayoutView, FrameLine, FrameLook, FramePane, FrameView, HaroSurface,
	HostId, HostPane, ProgramState, Segment, SidebarAgent, SidebarHost,
	CHROME_BORDER, CHROME_FOREGROUND, CHROME_MUTED, CHROME_SELECTED,
	CHROME_STRONG, ICON_CLOSE, ICON_SPLIT_DOWN, ICON_SPLIT_RIGHT, ICON_TERMINAL,
	ICON_UNZOOM, ICON_ZOOM, dragStep, lineBox, paneBox, paneHeaderRows,
	shownPath,
} from "../../../../surface/surface";
export { FrameLook, DEFAULT_FRAME_LOOK } from "../../../../surface/surface";

export const PANE_MARGIN: float64 = 6;
const MIN_GRAB_PIXELS: float64 = 6;
const LINE_GRAB_PIXELS: float64 = 7;

export function paneGutter(h: HaroSurface): float64 {
	const f = h.frame();
	const split = f.layout.divider.cols * h.metrics.cellWidth() +
		f.look.gapPixels;
	return Math.max(0, split - f.inset);
}

function headerGap(v: FrameView, m: CellMetrics): float64 {
	return Math.min(v.layout.divider.cols * m.cellWidth(),
		paneHeaderRows(v) * m.rowHeight());
}

export function paneHeaderHeight(v: FrameView, m: CellMetrics): float64 {
	return paneHeaderRows(v) * m.rowHeight() - headerGap(v, m);
}

function underHeader(s: Segment, v: FrameView): boolean {
	return s.axis == Axis.Stacked && paneHeaderRows(v) > 0;
}

function grabbable(s: Segment, v: FrameView): boolean {
	return !underHeader(s, v) || s.y == v.layout.lines[s.line].at;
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

function headerGapBox(s: Segment, v: FrameView, m: CellMetrics): Box {
	const gap = headerGap(v, m);
	const grab = v.look.gapPixels + Math.max(gap, MIN_GRAB_PIXELS);
	const gapMiddle = s.y * m.rowHeight() + gap / 2;
	return {
		left: s.x * m.cellWidth(),
		top: gapMiddle - grab / 2,
		width: s.length * m.cellWidth(),
		height: grab,
	};
}

function segmentBox(s: Segment, v: FrameView, m: CellMetrics): Box {
	if (underHeader(s, v)) { return headerGapBox(s, v, m); }
	const cellWidth = m.cellWidth();
	const rowHeight = m.rowHeight();
	return match (v.look.style) {
		DividerStyle.Cell => cellBox(s, cellWidth, rowHeight),
		DividerStyle.Line => lineBox(s, v.layout.divider, cellWidth, rowHeight,
			LINE_GRAB_PIXELS),
	};
}

interface DividerDrag {
	line: FrameLine | null;
	host: HostId;
	origin: float64;
}

function grabbed(
	this d: DividerDrag,
	h: HaroSurface,
	s: Segment,
	e: NeonEvent,
): void {
	const f = h.frame();
	const box = segmentBox(s, f, h.metrics);
	const vertical = s.axis == Axis.SideBySide;
	const line = f.layout.lines[s.line];
	const cell = vertical ? h.metrics.cellWidth() : h.metrics.rowHeight();
	const held = ((vertical ? s.x : s.y) - line.at) * cell;
	d.origin = held + (vertical
		? e.x - e.locationX - box.left
		: e.y - e.locationY - box.top);
	d.line = line;
	d.host = f.host;
}

function dragged(
	this d: DividerDrag,
	h: HaroSurface,
	e: NeonEvent,
): void {
	const held = d.line;
	if (held === null) { return; }
	const f = h.frame();
	const line = e.pressed && f.host == d.host
		? f.layout.lines.find((l: FrameLine): boolean =>
			l.before == held.before && l.axis == held.axis)
		: null;
	if (line === null) { d.line = null; return; }
	const vertical = line.axis == Axis.SideBySide;
	const cell = vertical ? h.metrics.cellWidth() : h.metrics.rowHeight();
	if (cell <= 0) { return; }
	const at = vertical ? e.x : e.y;
	const by = line.dragStep((at - d.origin) / cell, f.layout.divider);
	if (by == 0) { return; }
	h.run({
		kind: AppCommandKind.MoveDivider,
		host: f.host,
		pane: line.before,
		axis: line.axis,
		by: by,
	});
}

function DividerHandle(props: {
	haro: HaroSurface;
	segment: Accessor<Segment>;
	drag: DividerDrag;
}): NeonNode {
	const h = props.haro;
	const box = (): Box => segmentBox(props.segment(), h.frame(), h.metrics);
	return <View
		style={{
			position: "absolute",
			left: box().left,
			top: box().top,
			width: box().width,
			height: box().height,
			pointerEvents: "box-only",
			cursor: props.segment().axis == Axis.SideBySide
				? "col-resize" : "row-resize",
		}}
		onPointerDown={(e: NeonEvent): void => {
			props.drag.grabbed(h, props.segment(), e);
		}} />;
}

export struct PaneLabel {
	title: string;
	path: string;
	reported: boolean;
	state: ProgramState;
	app: string;
}

export function paneLabelOf(h: HaroSurface, at: HostPane): PaneLabel {
	const label: PaneLabel = {
		title: "Terminal", path: "", reported: false, state: ProgramState.Idle,
		app: "",
	};
	const host = h.hosts().find((x: SidebarHost): boolean =>
		x.id == (at.host as int32));
	if (host === null) { return label; }
	for (const tab of host.tabs) {
		for (const pane of tab.panes) {
			if (pane.id != (at.pane as int32)) { continue; }
			const agent = host.agents.find((a: SidebarAgent): boolean =>
				a.pane == pane.id);
			return {
				title: agent !== null && agent.app != "" ? agent.app
					: pane.title == "" ? "Terminal" : pane.title,
				path: shownPath(pane.cwd, host.home), reported: agent !== null,
				state: agent?.state ?? ProgramState.Idle, app: agent?.app ?? "",
			};
		}
	}
	return label;
}

export function HeaderButton(props: {
	haro: HaroSurface;
	icon: Accessor<string>;
	command: AppCommand;
}): NeonNode {
	const [hot, setHot] = createSignal<boolean>(false);
	return <Pressable
		style={{ marginLeft: 2, padding: 3, borderRadius: 4, flexShrink: 0,
			backgroundColor: hot() ? CHROME_SELECTED : "transparent" }}
		onHoverIn={(e: NeonEvent): void => { setHot(true); }}
		onHoverOut={(e: NeonEvent): void => { setHot(false); }}>
		<View onPointerDown={(e: NeonEvent): void => {
			if (e.button != 1 && e.button != 3) { return; }
			e.stopPropagation();
			props.haro.run(props.command);
		}}>
			<ChromeIcon icon={props.icon()}
				color={hot() ? CHROME_STRONG : CHROME_MUTED} />
		</View>
	</Pressable>;
}

export function PaneIcon(props: { haro: HaroSurface; at: HostPane }): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <View style={{ marginRight: 6, flexShrink: 0 }}>
		<Show when={label().reported} fallback={
			<ChromeSmallIcon icon={ICON_TERMINAL} color={CHROME_FOREGROUND} />}>
			<AgentIcon app={label().app} small={true} />
		</Show>
	</View>;
}

export function PaneTitle(props: {
	haro: HaroSurface;
	at: HostPane;
	showPath?: boolean;
}): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <ChromeClippedTitle spans={(props.showPath ?? true) ? [
		{ text: label().title, style: { color: CHROME_STRONG } },
		{ text: `   ${label().path}`, style: { color: CHROME_MUTED } },
	] : [{ text: label().title, style: { color: CHROME_STRONG } }]} />;
}

export function PaneState(props: {
	haro: HaroSurface;
	at: HostPane;
	showLabel?: boolean;
}): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <Show when={label().reported && label().state != ProgramState.Idle}>
		<AgentStatus state={label().state} showLabel={props.showLabel ?? true} />
	</Show>;
}

export function PaneButtons(props: {
	haro: HaroSurface;
	at: HostPane;
}): NeonNode {
	const h = props.haro;
	const at = props.at;
	return <View style={{ flexDirection: "row", flexShrink: 0, paddingTop: 1 }}>
		<HeaderButton haro={h} icon={ICON_SPLIT_RIGHT} command={{
			kind: AppCommandKind.SplitPane, axis: Axis.SideBySide,
			before: false, pane: at,
		}} />
		<HeaderButton haro={h} icon={ICON_SPLIT_DOWN} command={{
			kind: AppCommandKind.SplitPane, axis: Axis.Stacked,
			before: false, pane: at,
		}} />
		<HeaderButton haro={h}
			icon={h.frame().layout.zoomed ? ICON_UNZOOM : ICON_ZOOM}
			command={{ kind: AppCommandKind.ZoomPane, pane: at }} />
		<HeaderButton haro={h} icon={ICON_CLOSE}
			command={{ kind: AppCommandKind.ClosePane, pane: at }} />
	</View>;
}

export function PaneHeader(props: {
	haro: HaroSurface;
	at: HostPane;
	hovered?: Accessor<boolean>;
}): NeonNode {
	return <View style={{ flexDirection: "row", alignItems: "center",
		flexGrow: 1, minWidth: 0, overflow: "hidden", paddingRight: 8 }}>
		<PaneIcon haro={props.haro} at={props.at} />
		<PaneTitle haro={props.haro} at={props.at} />
		<PaneState haro={props.haro} at={props.at} />
		<Show when={props.hovered?.() ?? true}>
			<PaneButtons haro={props.haro} at={props.at} />
		</Show>
	</View>;
}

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
