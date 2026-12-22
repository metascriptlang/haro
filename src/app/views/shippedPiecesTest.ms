import { ensureDir, realpath, removeAll, writeFile } from "std/fs";
import { homeDir } from "std/os";
import { cwd } from "std/process";
import { Text } from "../../../../neon/src/components/primitives";
import { createRoot } from "../../../../neon/src/core/owner";
import { accessor } from "../../../../neon/src/core/signal";
import { flush } from "../../../../neon/src/core/runtime";
import { Dispose } from "../../../../neon/src/core/types";
import { element } from "../../../../neon/src/macros/ui/element";
import { HostNode, mockHost, mockNode, mockToString, render } from "../../../../neon/src/render/host";
import { NeonNode } from "../../../../neon/src/render/node";
import { HaroSurface, SidebarHost, SidebarTab } from "../../surface/surface";
import { ProgramNeed, ProgramState } from "../../vt/programStatus";
import { mockSurface } from "../surfaceTestSupport";
import { Overridable } from "../components/features/views/overridable";
import { close, reload } from "./reload";
import { UserViews } from "./userViews";

const VIEWS = `import { HaroViews, NeonNode, View, ViewProps } from "haro/views";
import { Brand, StatusBar, Tab, TabList, TabOf } from "haro/chrome";
import { AgentList, AgentName, AgentRowFrame, RowOf, SessionList, SessionName, SessionRowFrame } from "haro/sidebar";
import { PaneHeader } from "haro/pane";
import { HostPane } from "haro/surface";
import { CHROME_MUTED, ChromeText } from "haro/ui";

function Header(props: ViewProps): NeonNode {
	const at = JSON.parse<HostPane>(props.input ?? "{}");
	if (!at.ok) { throw new Error(at.error); }
	return <PaneHeader haro={props.haro} at={at.value} />;
}

export const views: HaroViews = {
	brand: (props: ViewProps): NeonNode => <View><Brand /><ChromeText text="mine" color={CHROME_MUTED} /></View>,
	tabs: (props: ViewProps): NeonNode =>
		<TabList haro={props.haro}>{(tab: TabOf): NeonNode => <Tab haro={props.haro} tab={tab} />}</TabList>,
	sessions: (props: ViewProps): NeonNode => <SessionList haro={props.haro}>
		{(row: RowOf): NeonNode => <SessionRowFrame haro={props.haro} row={row}><SessionName row={row} size={11} /></SessionRowFrame>}
	</SessionList>,
	agents: (props: ViewProps): NeonNode => <AgentList haro={props.haro}>
		{(row: RowOf): NeonNode => <AgentRowFrame haro={props.haro} row={row}><AgentName row={row} size={11} /></AgentRowFrame>}
	</AgentList>,
	status: (props: ViewProps): NeonNode => <StatusBar haro={props.haro} />,
	paneHeader: Header,
};
`;

function machine(): SidebarHost {
	const tabs: SidebarTab[] = [{
		id: 1, session: 1, title: "build", active: true, attention: false, zoomed: false,
		panes: [{ id: 1, title: "pane", cwd: "", branch: "main", focused: true, badge: "", argv: [] }],
	}];
	return {
		id: 0, label: "local", state: "", latency: "", reason: "", header: true, shown: true,
		live: true, tabs: tabs, metadataError: "", home: "",
		sessions: [{ id: 1, name: "Session 1", named: true, cwd: "", detail: "", upstream: "",
			ahead: 0, behind: 0, syncing: false, active: true, tabs: tabs }],
		agents: [{ id: "a", pane: 1, session: 1, sessionName: "Session 1", repo: "haro",
			title: "work item", app: "Pi", state: ProgramState.Working, need: ProgramNeed.None,
			progress: -1, message: "", focused: true, tab: 1 }],
	};
}

test "a views.ms rebuilds every shipped region from the pieces haro/* exports" {
	const repo = cwd().replaceAll("\\", "/");
	const dir = `${repo}/out/shippedPieces/config`;
	const _gone = removeAll(dir);
	assert ensureDir(dir).ok;
	assert writeFile(`${dir}/views.ms`, VIEWS).ok;
	const views = new UserViews({ file: `${dir}/views.ms`, api: `${repo}/assets/haro`,
		neon: realpath(`${repo}/../neon`), metascript: `${homeDir().replaceAll("\\", "/")}/.metascript` });
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const surface: HaroSurface = { ...mockSurface(), hosts: accessor((): SidebarHost[] => [machine()]) };
	const dispose = createRoot((d: Dispose): Dispose => { views.watch(surface); return d; });
	const loaded = views.reload();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const shown = (name: string, input: string): string => {
		const root = mockNode("root");
		const unmount = render(element(<Overridable views={views} name={name} input={input}
			fallback={(): NeonNode => <Text>shipped</Text>} />), mockHost(), root as unknown as HostNode);
		flush();
		const text = mockToString(root);
		unmount();
		return text;
	};
	try {
		const brand = shown("brand", "{}");
		assert brand.includes("Haro") && brand.includes("mine"), brand;
		const tabs = shown("tabs", "{}");
		assert tabs.includes("build") && !tabs.includes("shipped"), tabs;
		const sessions = shown("sessions", "{}");
		assert sessions.includes("Session 1") && sessions.includes("This computer"), sessions;
		const agents = shown("agents", "{}");
		assert agents.includes("work item") && agents.includes("haro"), agents;
		const status = shown("status", "{}");
		assert status.includes("1 agent") && status.includes("main"), status;
		const header = shown("paneHeader", `{"host":0,"pane":1}`);
		assert header.includes("Pi") && !header.includes("shipped"), header;
		assert errors.length == 0, errors.join("\n");
	} finally {
		dispose();
		views.close();
	}
}
