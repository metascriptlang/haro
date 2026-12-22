import { exit } from "std/process";
import { FakeServer } from "../../client/fakeServer";
import { Dial } from "../../client/link";
import { Action } from "../../input/bindings";
import { HostId } from "../../workspace/hosted";
import { PaneId } from "../../workspace/tree";
import {
	LinkState,
	WorkspaceView,
	addRemote,
	detachPanes,
	paneAt,
	primary,
	selectTab,
	shownHost,
	sidebarHosts,
	windowAction,
} from "../workspaceView";
import { Tally, checked, containsText, report, until } from "./probe";
import { modelOf, paneHas, typedMarker } from "./window";

function hostPaneHas(
	v: WorkspaceView,
	host: HostId,
	id: int32,
	wanted: string,
): boolean {
	const view = v.paneAt({ host: host, pane: id as PaneId })?.model.view ?? null;
	return view !== null && view.containsText(wanted);
}

export async function smokeHosts(
	v: WorkspaceView,
	fake: FakeServer,
	dial: Dial,
	stop: () => void,
): Promise<void> {
	const t: Tally = { failed: 0 };
	t.checked(
		await until((): boolean => v.area.cols > 0 && modelOf(v, 1) !== null),
		"the window attached to the local server and shows its pane 1",
	);
	await typedMarker(t, v, 1, "local-1");
	const remote = v.addRemote("fake", dial);
	t.checked(
		await until(
			(): boolean =>
				remote.state == LinkState.Connected && remote.panes.running.length == 1,
		),
		"the fake remote host attached and opened its pane 1",
	);
	const hosts = v.sidebarHosts();
	t.checked(
		hosts.length == 2 &&
			hosts[0].label == "local" &&
			hosts[1].label == "fake" &&
			hosts[1].tabs.length == 1,
		"the sidebar groups one tab under local and one under fake",
	);
	t.checked(
		await until((): boolean => hostPaneHas(v, remote.id, 1, "remote-marker")),
		"the remote pane 1 shows the fake server's screen",
	);
	t.checked(
		!paneHas(v, 1, "remote-marker"),
		"the local pane 1 does not show the remote's screen",
	);
	v.selectTab({ host: remote.id, tab: remote.w.tabs[0].id });
	t.checked(
		await until(
			(): boolean =>
				v.layout().panes.length == 1 && v.shownHost().id == remote.id,
		),
		"selecting the remote tab shows its pane",
	);
	v.paneAt({ host: remote.id, pane: 1 as PaneId })?.model.io.text(
		"echo to-fake\r",
		performance.now(),
	);
	t.checked(
		await until((): boolean => (fake.paneOf(1 as PaneId)?.seq ?? 0) > 0),
		"typing in the remote pane reaches the fake server",
	);
	t.checked(
		await until((): boolean => hostPaneHas(v, remote.id, 1, "to-fake")),
		"the remote pane shows what the fake server echoed",
	);
	fake.latest?.close();
	t.checked(
		await until((): boolean => remote.state == LinkState.Offline),
		"dropping the fake server's connection marks its host offline",
	);
	t.checked(
		v.sidebarHosts()[1].tabs.length == 1,
		"the offline host's tab stays listed",
	);
	t.checked(
		await until((): boolean => remote.state == LinkState.Connected),
		"the host reconnects after its first backoff",
	);
	v.windowAction(Action.GotoTab1);
	t.checked(
		await until((): boolean => v.shownHost().id == v.primary().id),
		"goto tab 1 shows the local tab again",
	);
	await typedMarker(t, v, 1, "local-2");
	const code = t.report("smoke-hosts");
	await v.detachPanes();
	stop();
	exit(code);
}
