import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { View } from "../../../../../../neon/src/components/primitives";
import { HaroSurface } from "../../../../surface/surface";
import { Overridable } from "../views/overridable";
import { UserViews } from "../../../views/userViews";
import { Sidebar } from "../sidebar/sidebar";
import { BrandSlot } from "./guestSlots";
import { StatusBar } from "./statusBar";
import { TabBar } from "./tabBar";
import { Brand, TopBar } from "./topBar";

const BLOCK_BOX: Style = { flexGrow: 1, flexDirection: "column" };

export function LayoutBlock(props: {
	haro: HaroSurface;
	views: UserViews | null;
	name: string;
	input: string;
	terminals: () => NeonNode;
}): NeonNode {
	const h = props.haro;
	const brand = (): NeonNode => <BrandSlot views={props.views} />;
	const shipped = (): NeonNode => match (props.name) {
		"brand" => <Brand />,
		"tabs" => <TabBar haro={h} />,
		"topBar" => <TopBar haro={h} brand={brand} />,
		"sidebar" => <Sidebar haro={h} />,
		"sessions" => <Sidebar haro={h} section="sessions" />,
		"agents" => <Sidebar haro={h} section="agents" />,
		"terminals" => props.terminals(),
		"status" | "statusBar" => <StatusBar haro={h} />,
		_ => <View />,
	};
	return <Overridable views={props.views} name={props.name}
		input={props.input} box={BLOCK_BOX} fallback={shipped} />;
}
