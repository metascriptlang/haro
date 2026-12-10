import { Accessor, createSignal, untrack } from "../../../../../../neon/src/core/signal";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Pressable, View } from "../../../../../../neon/src/components/primitives";
import {
	AgentIcon, AppCommand, AppCommandKind, Axis, Box, CARD_RADIUS, CellMetrics, ChromeClippedTitle, ChromeIcon,
	ChromeSmallIcon, DividerStyle, CHROME_BORDER, CHROME_FOREGROUND, CHROME_MUTED, CHROME_SELECTED, CHROME_STRONG,
	ICON_CLOSE, ICON_SPLIT_DOWN, ICON_SPLIT_RIGHT, ICON_TERMINAL, ICON_UNZOOM, ICON_ZOOM,
	ProgramState, SidebarAgent, AgentStatus, shownPath,
	FrameLayoutView, FrameLine, FrameLook, FramePane, FrameView, HaroSurface,
	HostId, HostPane, PaneId, Segment, SidebarHost, dragStep,
	lineBox, paneBox, paneHeaderRows,
} from "../../../../surface/surface";
export { FrameLook, DEFAULT_FRAME_LOOK } from "../../../../surface/surface";

const MIN_GRAB_PIXELS: float64 = 6;
const LINE_PIXELS: float64 = 1;
const LINE_GRAB_PIXELS: float64 = 7;

export interface PaneFrameProps {
	haro: HaroSurface;
	pane: (at: HostPane) => NeonNode;
	remainderAtLeft?: () => boolean;
	contextMenu?: (at: HostPane, x: number, y: number) => void;
	header?: (at: HostPane, stock: () => NeonNode) => NeonNode;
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

function underHeader(s: Segment, v: FrameView): boolean {
	return s.axis == Axis.Stacked && paneHeaderRows(v) > 0;
}

function grabbable(s: Segment, v: FrameView): boolean {
	return !underHeader(s, v) || s.y == v.layout.lines[s.line].at;
}

function headerGap(v: FrameView, m: CellMetrics): float64 {
	return Math.min(v.layout.divider.cols * m.cellWidth(),
		paneHeaderRows(v) * m.rowHeight());
}

export function paneHeaderHeight(v: FrameView, m: CellMetrics): float64 {
	return paneHeaderRows(v) * m.rowHeight() - headerGap(v, m);
}

function segmentBox(s: Segment, v: FrameView, m: CellMetrics): Box {
	if (underHeader(s, v)) {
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
	if (v.look.style == DividerStyle.Cell) { return cellBox(s, m.cellWidth(), m.rowHeight()); }
	return lineBox(s, v.layout.divider, m.cellWidth(), m.rowHeight(), LINE_GRAB_PIXELS);
}

function grabbed(this d: Drag, h: HaroSurface, s: Segment, e: NeonEvent): void {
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

export struct PaneLabel {
	title: string;
	path: string;
	reported: boolean;
	state: ProgramState;
	app: string;
}

export function paneLabelOf(h: HaroSurface, at: HostPane): PaneLabel {
	const label: PaneLabel = {
		title: "Terminal", path: "", reported: false, state: ProgramState.Idle, app: "",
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

export function HeaderButton(props: { haro: HaroSurface; icon: Accessor<string>; command: AppCommand }): NeonNode {
	const [hot, setHot] = createSignal<boolean>(false);
	return <Pressable
		style={{ marginLeft: 2, padding: 3, borderRadius: 4, flexShrink: 0,
			backgroundColor: hot() ? CHROME_SELECTED : "transparent" }}
		onHoverIn={(e: NeonEvent): void => { setHot(true); }}
		onHoverOut={(e: NeonEvent): void => { setHot(false); }}>
		<View onPointerDown={(e: NeonEvent): void => {
			if (e.button == 1 || e.button == 3) { e.stopPropagation(); props.haro.run(props.command); }
		}}>
			<ChromeIcon icon={props.icon()} color={hot() ? CHROME_STRONG : CHROME_MUTED} />
		</View>
	</Pressable>;
}

export function PaneIcon(props: { haro: HaroSurface; at: HostPane }): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <View style={{ marginRight: 6, flexShrink: 0 }}>
		<Show when={label().reported}
			fallback={<ChromeSmallIcon icon={ICON_TERMINAL} color={CHROME_FOREGROUND} />}>
			<AgentIcon app={label().app} small={true} />
		</Show>
	</View>;
}

export function PaneTitle(props: { haro: HaroSurface; at: HostPane; showPath?: boolean }): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <ChromeClippedTitle spans={(props.showPath ?? true) ? [
		{ text: label().title, style: { color: CHROME_STRONG } },
		{ text: `   ${label().path}`, style: { color: CHROME_MUTED } },
	] : [{ text: label().title, style: { color: CHROME_STRONG } }]} />;
}

export function PaneState(props: { haro: HaroSurface; at: HostPane; showLabel?: boolean }): NeonNode {
	const label = (): PaneLabel => paneLabelOf(props.haro, props.at);
	return <Show when={label().reported && label().state != ProgramState.Idle}>
		<AgentStatus state={label().state} showLabel={props.showLabel ?? true} />
	</Show>;
}

export function PaneButtons(props: { haro: HaroSurface; at: HostPane }): NeonNode {
	const h = props.haro;
	const at = props.at;
	return <View style={{ flexDirection: "row", flexShrink: 0, paddingTop: 1 }}>
		<HeaderButton haro={h} icon={ICON_SPLIT_RIGHT}
			command={{ kind: AppCommandKind.SplitPane, axis: Axis.SideBySide, before: false, pane: at }} />
		<HeaderButton haro={h} icon={ICON_SPLIT_DOWN}
			command={{ kind: AppCommandKind.SplitPane, axis: Axis.Stacked, before: false, pane: at }} />
		<HeaderButton haro={h} icon={h.frame().layout.zoomed ? ICON_UNZOOM : ICON_ZOOM}
			command={{ kind: AppCommandKind.ZoomPane, pane: at }} />
		<HeaderButton haro={h} icon={ICON_CLOSE}
			command={{ kind: AppCommandKind.ClosePane, pane: at }} />
	</View>;
}

export function PaneHeader(props: { haro: HaroSurface; at: HostPane; hovered?: Accessor<boolean> }): NeonNode {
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

export function PaneFrame(props: PaneFrameProps): NeonNode {
	const h = props.haro;
	const m = h.metrics;
	const frame = (): FrameLayoutView => h.frame().layout;
	const look = (): FrameLook => h.frame().look;
	const drag: Drag = { line: null, host: 0 as HostId, origin: 0 };
	const headerHeight = (): float64 => paneHeaderHeight(h.frame(), m);
	const atLeft = (): boolean => props.remainderAtLeft?.() ?? false;
	const paneView = (item: Accessor<FramePane>): NeonNode => {
		const at = untrack((): HostPane => ({ host: h.frame().host, pane: item().id }));
		const [hovered, setHovered] = createSignal<boolean>(false);
		const stock = (): NeonNode => <PaneHeader haro={h} at={at} hovered={hovered} />;
		const box = (): Box => {
			const f = frame();
			return paneBox(item().rect, f.cols, f.rows, m.cellWidth(), m.rowHeight(), look().gapPixels);
		};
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
				if (e.button != 2 && at.pane != frame().focused) { h.run({ kind: AppCommandKind.FocusPane, pane: at }); }
			}}
			onPointerUp={(e: NeonEvent): void => {
				if (e.button == 2 && props.contextMenu !== null) {
					e.stopPropagation(); props.contextMenu?.(at, e.x, e.y);
				}
			}}>
			<View style={{ position: "absolute", left: 0, top: 0,
				right: 0, bottom: 0, borderRadius: CARD_RADIUS,
				overflow: "hidden" }}>
			<Show when={headerHeight() > 0}>
				<Pressable style={{ position: "absolute", left: 0, right: 0,
					top: 0, height: headerHeight(), paddingLeft: 8,
					flexDirection: "row", alignItems: "center", overflow: "hidden",
					backgroundColor: h.paneBackground(at) }}
					onHoverIn={(e: NeonEvent): void => { setHovered(true); }}
					onHoverOut={(e: NeonEvent): void => { setHovered(false); }}>
					{props.header ? props.header(at, stock) : stock()}
					<View style={{ position: "absolute", left: 0, right: 0, bottom: 0,
						height: LINE_PIXELS, backgroundColor: CHROME_BORDER }} />
				</Pressable>
			</Show>
			<View style={{ position: "absolute", left: 0, top: headerHeight(),
				right: 0, bottom: 0, overflow: "hidden" }}>
				{props.pane(at)}
			</View>
			</View>
			<Show when={frame().divider.cols > 0}>
				<View style={{
					position: "absolute", left: 0, top: 0,
					right: 0, bottom: 0, borderWidth: 1,
					borderRadius: CARD_RADIUS,
					borderColor: colourOf(look(), at.pane == frame().focused),
					pointerEvents: "none",
				}} />
			</Show>
		</View>;
	};
	const segmentView = (item: Accessor<Segment>, index: number): NeonNode => {
		const box = (): Box => segmentBox(item(), h.frame(), m);
		return <View
			style={{
				position: "absolute",
				left: box().left,
				top: box().top,
				width: box().width,
				height: box().height,
				pointerEvents: "box-only",
				cursor: item().axis == Axis.SideBySide ? "col-resize" : "row-resize",
			}}
			onPointerDown={(e: NeonEvent): void => { drag.grabbed(h, item(), e); }} />;
	};
	return <View
		style={{ flexGrow: 1, flexShrink: 1, flexBasis: 0 }}
		onPointerMove={(e: NeonEvent): void => { drag.dragged(h, e); }}
		onPointerUp={(e: NeonEvent): void => { drag.line = null; }}>
		<View
			style={{
				position: "absolute",
				left: atLeft() ? null : h.frame().inset,
				right: atLeft() ? h.frame().inset : null,
				bottom: h.frame().inset,
				width: frame().cols * m.cellWidth(),
				height: frame().rows * m.rowHeight(),
			}}>
			<For each={frame().panes} keyed={(p: FramePane): string => `${h.frame().host as int32}:${p.id as int32}`}>
				{paneView}
			</For>
			<For each={frame().segments.filter((s: Segment): boolean => grabbable(s, h.frame()))}
				keyed={false}>{segmentView}</For>
		</View>
	</View>;
}
