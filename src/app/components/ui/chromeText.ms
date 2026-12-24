import { Accessor, createSignal } from "../../../../../neon/src/core/signal";
import { NeonEvent } from "../../../../../neon/src/render/event";
import {
	Host, HostNode, NeonNode, TextSpan,
} from "../../../../../neon/src/render/hostTypes";
import { Style } from "../../../../../neon/src/render/style";
import {
	Text, ViewHandle,
} from "../../../../../neon/src/components/primitives";
import {
	CHROME_FONT_FAMILY, ICON_FONT_FAMILY, WINDOW_ICON_FONT_FAMILY,
} from "../../theme";
import { inkCentre } from "./inkCentre";
when (c) {
	import {
		FontStyle, registerFace,
	} from "../../../../../void/src/void2d/font";
}
when (windows) {
	import { exists } from "std/fs";
	import { env } from "std/process";

	function windowIconFont(): string {
		const fonts = `${env.get("WINDIR")}/Fonts`;
		const windows11 = `${fonts}/SegoeIcons.ttf`;
		return exists(windows11) ? windows11 : `${fonts}/segmdl2.ttf`;
	}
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
		registerFace(`${assets}/LucideIcons.ttf`, ICON_FONT_FAMILY, 400,
			FontStyle.Normal);
		when (windows) {
			registerFace(windowIconFont(), WINDOW_ICON_FONT_FAMILY, 400,
				FontStyle.Normal);
		}
	}
}

export function ChromeAvatarLetter(props: {
	text: Accessor<string>;
	size: float32;
	box: float64;
}): NeonNode {
	return (host: Host, parent: HostNode, before: HostNode | null): void => {
		const style = (): Style => {
			const base: Style = { fontFamily: CHROME_FONT_FAMILY,
				fontSize: props.size, color: "#ffffff", flexShrink: 0 };
			if (host.paragraph === null) { return base; }
			const centre = inkCentre(props.text(), props.size, props.box);
			const half = props.box / 2;
			return { ...base, position: "absolute", width: props.box,
				left: centre === null ? 0 : half - centre[0],
				top: centre === null ? 0 : half - centre[1] };
		};
		const label: NeonNode = <Text numberOfLines={1} ellipsizeMode="tail"
			style={style()}>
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
				? inkCentre(props.text(), (props.size ?? 12) as float32, measured)
				: null;
			return centre === null ? null : height / 2 - centre[1];
		};
		label(top, (h: ViewHandle): void => {
			host.addEvent(h.node, "onLayout", (event: NeonEvent): void => {
				setWidth(event.width);
			});
		})(host, parent, before);
	};
}

function shrinkingLine(
	text: Accessor<string>,
	color: Accessor<string>,
	size: float64,
	height: float64,
): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: size,
		height: height,
		flexShrink: 1,
	}} spans={[{ text: text(), style: { color: color() } }]} />;
}

export function ChromeCaption(props: {
	text: Accessor<string>;
	color: Accessor<string>;
	size?: float64 | null;
}): NeonNode {
	return shrinkingLine(props.text, props.color, props.size ?? 11, 16);
}

export function ChromeTitle(props: {
	text: Accessor<string>;
	color: Accessor<string>;
	size?: float64 | null;
}): NeonNode {
	return shrinkingLine(props.text, props.color, props.size ?? 13, 18);
}

function iconGlyph(
	icon: Accessor<string>,
	color: Accessor<string>,
	fontSize: float64,
	box: float64,
	family: string = ICON_FONT_FAMILY,
): NeonNode {
	return <Text numberOfLines={1} style={{
		fontFamily: family,
		fontSize: fontSize,
		width: box,
		height: box,
		flexShrink: 0,
	}} spans={[{ text: icon(), style: { color: color() } }]} />;
}

export const CHROME_ICON_SIZE: float64 = 16;

export function ChromeIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return iconGlyph(props.icon, props.color, 14, CHROME_ICON_SIZE);
}

export const CHROME_SMALL_ICON_SIZE: float64 = 14;

export function ChromeSmallIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return iconGlyph(props.icon, props.color, 12, CHROME_SMALL_ICON_SIZE);
}

export const WINDOW_ICON_SIZE: float64 = 10;

export function ChromeWindowIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return iconGlyph(props.icon, props.color, WINDOW_ICON_SIZE,
		WINDOW_ICON_SIZE, WINDOW_ICON_FONT_FAMILY);
}

const STATUS_ICON_SIZE: float64 = 14;

export function ChromeStatusIcon(props: {
	icon: Accessor<string>;
	color: Accessor<string>;
}): NeonNode {
	return iconGlyph(props.icon, props.color, 13, STATUS_ICON_SIZE);
}

export function iconSpan(glyph: string, color: string): TextSpan {
	return { text: glyph,
		style: { fontFamily: ICON_FONT_FAMILY, color: color } };
}

function clippedLine(
	spans: Accessor<TextSpan[]>,
	size: number,
	height: number,
): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: size,
		height: height,
		flexGrow: 1,
		flexShrink: 1,
		minWidth: 0,
	}} spans={spans()} />;
}

export function ChromeClippedLine(props: {
	spans: Accessor<TextSpan[]>;
}): NeonNode {
	return clippedLine(props.spans, 11, 16);
}

export function ChromeClippedTitle(props: {
	spans: Accessor<TextSpan[]>;
}): NeonNode {
	return clippedLine(props.spans, 13, 18);
}

export function ChromeStatusText(props: {
	spans: Accessor<TextSpan[]>;
}): NeonNode {
	return <Text numberOfLines={1} ellipsizeMode="tail" style={{
		fontFamily: CHROME_FONT_FAMILY,
		fontSize: 11.8,
		height: 16,
		flexShrink: 1,
		minWidth: 0,
	}} spans={props.spans()} />;
}
