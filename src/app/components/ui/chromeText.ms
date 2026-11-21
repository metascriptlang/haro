import { Accessor } from "../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../neon/src/render/node";
import { TextSpan } from "../../../../../neon/src/render/hostTypes";
import { Text, View } from "../../../../../neon/src/components/primitives";
import { CHROME_FONT_FAMILY, ICON_FONT_FAMILY } from "../../theme";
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

export function ChromeText(props: {
	text: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: 12,
		height: 18,
		flexShrink: 1,
	}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
}

export function ChromeCaption(props: {
	text: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: 11,
		height: 16,
		flexShrink: 1,
	}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
}

export function ChromeTitle(props: {
	text: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: 13,
		height: 18,
		flexShrink: 1,
	}} spans={[{ text: props.text(), style: { color: props.color() } }]} />;
}

export function ChromeIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return <Text numberOfLines={1} style={{
		fontFamily: ICON_FONT_FAMILY,
		fontSize: 14,
		width: 16,
		height: 16,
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
