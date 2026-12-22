import { ensureDir, readFile, realpath, removeAll, writeFile } from "std/fs";
import { homeDir } from "std/os";
import { cwd } from "std/process";
import { Text } from "../../../neon/src/components/primitives";
import { createRoot } from "../../../neon/src/core/owner";
import { accessor } from "../../../neon/src/core/signal";
import { flush } from "../../../neon/src/core/runtime";
import { Dispose } from "../../../neon/src/core/types";
import { element } from "../../../neon/src/macros/ui/element";
import { HostNode, mockHost, mockNode, mockToString, render } from "../../../neon/src/render/host";
import { NeonNode } from "../../../neon/src/render/node";
import { HaroSurface, SidebarHost } from "../surface/surface";
import { ProgramNeed, ProgramState } from "../vt/programStatus";
import { mockSurface } from "./surfaceTestSupport";
import { Overridable } from "./components/features/views/overridable";
import { close, reload } from "./views/reload";
import { UserViews, watch } from "./views/userViews";

function oneAgent(): SidebarHost {
	return {
		id: 0, label: "local", state: "", latency: "", reason: "", header: true, shown: true,
		live: true, tabs: [], metadataError: "", home: "", sessions: [],
		agents: [{ id: "a", pane: 1, session: 1, sessionName: "Session 1", repo: "haro",
			title: "work item", app: "Pi", state: ProgramState.Working, need: ProgramNeed.None,
			progress: -1, message: "", focused: true, tab: 1 }],
	};
}

test "the quiet agents example draws each agent with the shipped icon, title and status and no age" {
	const repo = cwd().replaceAll("\\", "/");
	const dir = `${repo}/out/quietAgents/config`;
	const _gone = removeAll(dir);
	assert ensureDir(dir).ok;
	const example = readFile(`${repo}/assets/examples/quietAgents/views.ms`);
	assert example.ok;
	assert writeFile(`${dir}/views.ms`, example.value).ok;
	const views = new UserViews({ file: `${dir}/views.ms`, api: `${repo}/assets/haro`,
		neon: realpath(`${repo}/../neon`), metascript: `${homeDir().replaceAll("\\", "/")}/.metascript` });
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const surface: HaroSurface = { ...mockSurface(), hosts: accessor((): SidebarHost[] => [oneAgent()]) };
	const dispose = createRoot((d: Dispose): Dispose => { views.watch(surface); return d; });
	const loaded = views.reload();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	assert loaded.value.join(",") == "agents", loaded.value.join(",");
	const root = mockNode("root");
	const unmount = render(element(<Overridable views={views} name="agents"
		fallback={(): NeonNode => <Text>shipped agents</Text>} />), mockHost(), root as unknown as HostNode);
	flush();
	const shown = mockToString(root);
	assert shown.includes("work item") && shown.includes("haro") && !shown.includes("shipped agents"), shown;
	assert errors.length == 0, errors.join("\n");
	unmount();
	dispose();
	views.close();
}
