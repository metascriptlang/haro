import { NeonNode } from "../../../../../../neon/src/render/node";
import { Style } from "../../../../../../neon/src/render/style";
import { TerminalMenuProps } from "../../../../surface/frame";
import { HaroSurface, HostPane } from "../../../../surface/surface";
import { Overridable } from "../views/overridable";
import { UserViews } from "../../../views/userViews";
import { Sidebar } from "../sidebar/sidebar";
import { MenuContent, PaneMenuTarget } from "./paneMenu";
import { StatusBar } from "./statusBar";
import { Brand, TopBar } from "./topBar";

const BAR_BOX: Style = { flexDirection: "column", flexShrink: 0 };
const MENU_BOX: Style = { flexDirection: "column" };

export function BrandSlot(props: { views: UserViews | null }): NeonNode {
	return <Overridable views={props.views} name="brand"
		fallback={(): NeonNode => <Brand />} />;
}

export function TopBarSlot(props: {
	haro: HaroSurface;
	views: UserViews | null;
}): NeonNode {
	const h = props.haro;
	const brand = (): NeonNode => <BrandSlot views={props.views} />;
	return <Overridable views={props.views} name="topBar" box={BAR_BOX}
		fallback={(): NeonNode =>
			<TopBar haro={h} leftSidebar={h.sidebarLeft} brand={brand}
				buttonsInCorner={true} />} />;
}

export function SidebarSlot(props: {
	haro: HaroSurface;
	views: UserViews | null;
}): NeonNode {
	const section = (name: string, shipped: () => NeonNode): NeonNode =>
		<Overridable views={props.views} name={name} fallback={shipped}
			box={{ flexDirection: "column", flexGrow: name == "agents" ? 1 : 0,
				flexShrink: 1, minHeight: 0 }} />;
	return <Overridable views={props.views} name="sidebar" box={BAR_BOX}
		fallback={(): NeonNode =>
			<Sidebar haro={props.haro} slot={section} />} />;
}

export function StatusBarSlot(props: {
	haro: HaroSurface;
	views: UserViews | null;
}): NeonNode {
	return <Overridable views={props.views} name="statusBar" box={BAR_BOX}
		fallback={(): NeonNode => <StatusBar haro={props.haro} />} />;
}

export function paneHeaderSlot(
	views: UserViews | null,
): (at: HostPane, stock: () => NeonNode) => NeonNode {
	return (at: HostPane, stock: () => NeonNode): NeonNode =>
		<Overridable views={views} name="paneHeader"
			input={JSON.stringify(at)} fallback={stock} />;
}

export function terminalMenuSlot(views: UserViews): MenuContent {
	return (target: PaneMenuTarget, stock: () => NeonNode): NeonNode => {
		const input: TerminalMenuProps = { at: target.at, active: target.active };
		return <Overridable views={views} name="terminalMenu"
			input={JSON.stringify(input)} box={MENU_BOX} fallback={stock} />;
	};
}
