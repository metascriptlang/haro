import { Accessor } from "../../../../../neon/src/core/signal";
import { Host, HostNode, NeonNode, TextSpan } from "../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../neon/src/render/style";
import { Text, View } from "../../../../../neon/src/components/primitives";
import { familyFont } from "../../../../../neon/src/platform/void/host";
import { glyphInkBox } from "../../../../../void/src/void2d/face";
import {
	Align, NO_GLYPH, PLAIN_LINES, TextStyle, Truncate, shapeText, wrapText,
} from "../../../../../void/src/void2d/textLayout";
import { CHROME_FONT_FAMILY, ICON_FONT_FAMILY } from "../../theme";
when (voidColourEmoji) {
	import { ColourGlyph, colourTileBox, hasColourTables } from "../../../../../void/src/void2d/face";
}
when (c) {
	import { FontStyle, registerFace } from "../../../../../void/src/void2d/font";
}

export function registerChromeFont(assets: string = "assets"): void {
	when (c && macos) {
		registerFace("/System/Library/Fonts/SFNS.ttf", CHROME_FONT_FAMILY,
			400, FontStyle.Normal);
	}
	when (c) {
		registerFace(`${assets}/LucideIcons.ttf`, ICON_FONT_FAMILY, 400, FontStyle.Normal);
	}
}

const INK_SAMPLE_SCALE: float32 = 16.0;

function avatarOffset(text: string, size: float32, side: float64): [float64, float64] {
	const font = familyFont(CHROME_FONT_FAMILY, 400, false);
	if (!font.ok) { throw new Error(`chrome avatar font: ${font.error.toString()}`); }
	const style: TextStyle = { font: font.value, size, maxWidth: side as float32, align: Align.Left };
	const shaped = shapeText(text, style, [], []);
	if (!shaped.ok) { throw new Error(`chrome avatar glyph: ${shaped.error.toString()}`); }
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
	return left > right ? [0, 0] : [(side - left - right) / 2, (side - top - bottom) / 2];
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
			const [left, top] = avatarOffset(props.text(), props.size, props.box);
			return { ...base, position: "absolute", left, top, width: props.box };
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
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: props.size ?? 12,
		height: 18,
		flexShrink: 1,
	}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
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

export function ChromeSmallIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} style={{
		fontFamily: ICON_FONT_FAMILY,
		fontSize: 12,
		width: 14,
		height: 14,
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
