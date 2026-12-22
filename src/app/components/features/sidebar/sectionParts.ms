import { Accessor } from "../../../../../../neon/src/core/signal";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { View } from "../../../../../../neon/src/components/primitives";
import { CHROME_ICON_SIZE, ChromeCaption } from "../../ui/chromeText";
import { CHROME_MUTED } from "../../../theme";

export const INSET: float64 = 8;
export const CAPTION_SIZE: float64 = 12;
export const TEXT_SIZE: float64 = 13;
export const ROW_HEIGHT: float64 = 24;
export const AGENT_ROW_HEIGHT: float64 = 30;
const ICON_GAP: float64 = 8;

export function SectionLabel(props: { text: Accessor<string> }): NeonNode {
	return <View style={{ height: 24, paddingLeft: INSET, flexShrink: 0,
		justifyContent: "center" }}>
		<ChromeCaption size={CAPTION_SIZE} text={props.text()}
			color={CHROME_MUTED} />
	</View>;
}

export function IconColumn(props: { children: NeonNode }): NeonNode {
	return <View style={{ width: CHROME_ICON_SIZE, height: CHROME_ICON_SIZE,
		marginRight: ICON_GAP, flexShrink: 0, alignItems: "center",
		justifyContent: "center" }}>
		{props.children}
	</View>;
}
