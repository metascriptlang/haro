import { Action } from "../../input/bindings";
import { HostPane } from "../../workspace/hosted";
import { Desktop } from "../components/features/terminal/paneModel";
import { shellExited } from "./closing";
import { contextOf } from "./linkedHost";
import { viewCommand, windowAction } from "./commands";
import { learnMetadata, looking } from "./paneMetadata";
import { redraw } from "./redraw";
import { showHosts } from "./sidebarHosts";
import { WorkspaceView, hostOf } from "./view";

export function desktopFor(v: WorkspaceView, id: HostPane): Desktop {
	const h = v.host;
	return {
		setTitle: (title: string, belled: boolean): void => {
			v.redraw();
			const _metadata = v.learnMetadata(id);
		},
		notify: (title: string, body: string): void =>
			v.app.notify(title, body, false),
		openLink: (uri: string): void => {
			v.app.openLink(uri, id);
		},
		attention: h.attention,
		setHand: h.setHand,
		exited: (code: int32): void => {
			v.shellExited(id, code);
		},
		windowAction: (action: Action): void => {
			v.windowAction(action);
		},
		viewCommand: (named: string): void => {
			v.viewCommand(named);
		},
		looking: (on: boolean): void => {
			v.looking(id, on);
		},
		stoppingKey: (): void => {
			v.chime.stoppedByKey(id, v.hostOf(id.host)?.contextOf(id.pane) ?? null);
		},
		stateChanged: (): void => {
			v.showHosts();
		},
	};
}
