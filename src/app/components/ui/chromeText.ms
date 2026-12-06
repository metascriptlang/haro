import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { Host, HostNode, NeonNode, TextSpan } from "../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../neon/src/render/style";
import { Text, View, ViewHandle } from "../../../../../neon/src/components/primitives";
import { CHROME_FONT_FAMILY, ICON_FONT_FAMILY } from "../../theme";
when (c && voidColourEmoji) {
	import { ColourGlyph, colourTileBox, hasColourTables } from "../../../../../void/src/void2d/face";
}
when (c) {
	import { FontStyle, registerFace } from "../../../../../void/src/void2d/font";
	import { familyFont } from "../../../../../neon/src/platform/void/host";
	import { glyphInkBox } from "../../../../../void/src/void2d/face";
	import {
		Align, NO_GLYPH, PLAIN_LINES, TextStyle, Truncate, shapeText, wrapText,
	} from "../../../../../void/src/void2d/textLayout";
}

export function registerChromeFont(assets: string = "assets"): void {
	when (c) {
		when (macos) {
			registerFace("/System/Library/Fonts/SFNS.ttf", CHROME_FONT_FAMILY,
				400, FontStyle.Normal);
		} else {
			registerFace(`${assets}/JetBrainsMonoNL-Regular.ttf`,
				CHROME_FONT_FAMILY, 400, FontStyle.Normal);
		}
		registerFace(`${assets}/LucideIcons.ttf`, ICON_FONT_FAMILY, 400, FontStyle.Normal);
	}
}

// A views.ms guest runs on the Raiser, which has no font shaping; its chrome text centres by its box.
when (c) {
	const INK_SAMPLE_SCALE: float32 = 16.0;

	function inkCentre(text: string, size: float32, width: float64): [float64, float64] | null {
		const font = familyFont(CHROME_FONT_FAMILY, 400, false);
		if (!font.ok) { throw new Error(`chrome ink font: ${font.error.toString()}`); }
		const style: TextStyle = { font: font.value, size, maxWidth: width as float32, align: Align.Left };
		const shaped = shapeText(text, style, [], []);
		if (!shaped.ok) { throw new Error(`chrome ink glyph: ${shaped.error.toString()}`); }
		const laid = wrapText(shaped.value, style, { ...PLAIN_LINES, truncate: Truncate.End });
		let left: float32 = 1e30;
		let top: float32 = 1e30;
		let right: float32 = -1e30;
		let bottom: float32 = -1e30;
		for (const glyph of laid.glyphs) {
			if (glyph.glyph == NO_GLYPH) { continue; }
			let [l, t, r, b] = glyphInkBox(glyph.face, glyph.glyph, glyph.size * INK_SAMPLE_SCALE);
			when (voidColourEmoji) {
				if (hasColourTables(glyph.face)) {
					const box = colourTileBox(glyph.face, glyph.glyph, glyph.size);
					if (box.glyph == ColourGlyph.Present) {
						l = (box.left as float32) * INK_SAMPLE_SCALE;
						t = (box.top as float32) * INK_SAMPLE_SCALE;
						r = (box.right as float32) * INK_SAMPLE_SCALE;
						b = (box.bottom as float32) * INK_SAMPLE_SCALE;
					}
				}
			}
			if (l >= r || t >= b) { continue; }
			const x = glyph.x + glyph.offsetX;
			const y = laid.lines[glyph.line].baseline + glyph.offsetY;
			left = Math.min(left, x + l / INK_SAMPLE_SCALE) as float32;
			top = Math.min(top, y + t / INK_SAMPLE_SCALE) as float32;
			right = Math.max(right, x + r / INK_SAMPLE_SCALE) as float32;
			bottom = Math.max(bottom, y + b / INK_SAMPLE_SCALE) as float32;
		}
		return left > right ? null : [(left + right) / 2, (top + bottom) / 2];
	}
} else {
	function inkCentre(text: string, size: float32, width: float64): [float64, float64] | null {
		return null;
	}
}

export function ChromeAvatarLetter(props: {
	text: Accessor<string>;
	size: float32;
	box: float64;
}): NeonNode {
	return (host: Host, parent: HostNode, before: HostNode | null): void => {
		const style = (): Style => {
			const base: Style = { fontFamily: CHROME_FONT_FAMILY, fontSize: props.size,
				color: "#ffffff", flexShrink: 0 };
			if (host.paragraph === null) { return base; }
			const centre = inkCentre(props.text(), props.size, props.box);
			const half = props.box / 2;
			return { ...base, position: "absolute", width: props.box,
				left: centre === null ? 0 : half - centre[0],
				top: centre === null ? 0 : half - centre[1] };
		};
		const label: NeonNode = <Text numberOfLines={1} ellipsizeMode="tail" style={style()}>
			{props.text()}
		</Text>;
		label(host, parent, before);
	};
}

export function ChromeText(props: {
	text: Accessor<string>;
	color: Accessor<string>;
	size?: float64 | null;
	inkCentred?: boolean;
}): NeonNode {
	const height: float64 = 18;
	const label = (
		top: () => float64 | null, ref: ((h: ViewHandle) => void) | null,
	): NeonNode =>
		<Text numberOfLines={1} ellipsizeMode="tail" ref={ref} style={{
			fontFamily: CHROME_FONT_FAMILY, fontSize: props.size ?? 12, height,
			flexShrink: 1, top: top(),
		}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
	if (!props.inkCentred) { return label((): float64 | null => null, null); }
	return (host: Host, parent: HostNode, before: HostNode | null): void => {
		if (host.paragraph === null) {
			label((): float64 | null => null, null)(host, parent, before);
			return;
		}
		const [width, setWidth] = createSignal<float64>(0);
		const top = (): float64 | null => {
			const measured = width();
			const centre = measured > 0
				? inkCentre(props.text(), (props.size ?? 12) as float32, measured) : null;
			return centre === null ? null : height / 2 - centre[1];
		};
		label(top, (h: ViewHandle): void => {
			host.addEvent(h.node, "onLayout", (event: NeonEvent): void => {
				setWidth(event.width);
			});
		})(host, parent, before);
	};
}

export function ChromeCaption(props: {
	text: Accessor<string>;
	color: Accessor<string>;
	size?: float64 | null;
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: props.size ?? 11,
		height: 16,
		flexShrink: 1,
	}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
}

export function ChromeTitle(props: {
	text: Accessor<string>;
	color: Accessor<string>;
	size?: float64 | null;
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: props.size ?? 13,
		height: 18,
		flexShrink: 1,
	}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
}

export const CHROME_ICON_SIZE: float64 = 16;

export function ChromeIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} style={{
		fontFamily: ICON_FONT_FAMILY,
		fontSize: 14,
		width: CHROME_ICON_SIZE,
		height: CHROME_ICON_SIZE,
		flexShrink: 0,
	}} spans={[{ text: props.icon(), style: { color: props.color() } }]} />;
}

export const CHROME_SMALL_ICON_SIZE: float64 = 14;

export function ChromeSmallIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} style={{
		fontFamily: ICON_FONT_FAMILY,
		fontSize: 12,
		width: CHROME_SMALL_ICON_SIZE,
		height: CHROME_SMALL_ICON_SIZE,
		flexShrink: 0,
	}} spans={[{ text: props.icon(), style: { color: props.color() } }]} />;
}

function clippedLine(spans: Accessor<TextSpan[]>, size: number, height: number): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: size,
		height: height,
		flexGrow: 1,
		flexShrink: 1,
		minWidth: 0,
	}} spans={spans()} />;
}

export function ChromeClippedLine(props: { spans: Accessor<TextSpan[]> }): NeonNode {
	return clippedLine(props.spans, 11, 16);
}

export function ChromeClippedTitle(props: { spans: Accessor<TextSpan[]> }): NeonNode {
	return clippedLine(props.spans, 13, 18);
}

export function iconSpan(glyph: string, color: string): TextSpan {
	return { text: glyph, style: { fontFamily: ICON_FONT_FAMILY, color: color } };
}

export function ChromeStatusIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} style={{
		fontFamily: ICON_FONT_FAMILY,
		fontSize: 13,
		width: 14,
		height: 14,
		flexShrink: 0,
	}} spans={[{ text: props.icon(), style: { color: props.color() } }]} />;
}

export function ChromeStatusText(props: { spans: Accessor<TextSpan[]> }): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: 11.8,
		height: 16,
		flexShrink: 1,
		minWidth: 0,
	}} spans={props.spans()} />;
}
