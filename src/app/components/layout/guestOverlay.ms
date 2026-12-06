import { NeonNode } from "../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../neon/src/render/event";
import { Style } from "../../../../../neon/src/render/style";
import { View } from "../../../../../neon/src/components/primitives";
import { StyleSheet } from "../../../../../neon/src/api/styleSheet";
import { OverlayRequest } from "../../../surface/dialog";
import {
	DIALOG_BORDER, DIALOG_CARD, DIALOG_RADIUS, DIALOG_SHADOW, SCRIM, SCRIM_OPACITY,
} from "../../theme";

const POPUP_MARGIN: float64 = 8;

function span(v: float64): number | string {
	return v <= 1 ? `${v * 100}%` : v;
}

function frameOf(o: OverlayRequest): Style {
	const sized: Style = { width: span(o.width), maxHeight: span(o.height), flexDirection: "column",
		overflow: "hidden" };
	if (!o.framed) { return sized; }
	return { ...sized, backgroundColor: DIALOG_CARD, borderWidth: 1, borderColor: DIALOG_BORDER,
		borderRadius: DIALOG_RADIUS, boxShadow: DIALOG_SHADOW };
}

export function GuestOverlay(props: {
	overlay: OverlayRequest;
	dismiss: () => void;
	children: NeonNode;
}): NeonNode {
	const o = props.overlay;
	const body = (): NeonNode => <View style={frameOf(o)}
		onPointerDown={(e: NeonEvent): void => { e.stopPropagation(); }}>
		{props.children}
	</View>;
	const outside = (e: NeonEvent): void => { props.dismiss(); };
	return match (o.kind) {
		"dialog" => <View style={StyleSheet.absoluteFill}>
			<View style={[StyleSheet.absoluteFill, { backgroundColor: SCRIM, opacity: SCRIM_OPACITY }]}
				onPointerDown={o.modal ? null : outside} />
			<View style={[StyleSheet.absoluteFill, { alignItems: "center", justifyContent: "center",
				pointerEvents: "box-none" }]}>
				{body()}
			</View>
		</View>,
		"popup" => {
			const at = o.at;
			if (at === null) { throw new Error("internal: a popup overlay opened with no point"); }
			return <View style={StyleSheet.absoluteFill} onPointerDown={outside}>
				<View style={{ position: "absolute", left: Math.max(POPUP_MARGIN, at.x),
					top: Math.max(POPUP_MARGIN, at.y), pointerEvents: "box-none" }}>
					{body()}
				</View>
			</View>;
		},
		_ => { throw new Error(`internal: no overlay kind "${o.kind}"`); },
	};
}
