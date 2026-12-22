import { HostId, HostSession } from "../../workspace/hosted";
import { CommandKind, sessionWith } from "../../workspace/workspace";
import { MessageKind, tracksUpstream } from "../../server/protocol";
import { firstContext } from "../navigation";
import { notify } from "../components/features/terminal/paneModel";
import { displayName } from "./linkedHost";
import { showHost } from "./redraw";
import { sendTo } from "./send";
import { WorkspaceView, focusedModel, hostOf, show, shownHost } from "./view";

export function newSession(
	this v: WorkspaceView,
	host: HostId | null,
	name: string | null,
): void {
	const h = v.hostOf(host ?? v.shownHost().id);
	if (h === null) { return; }
	v.show(h.id);
	v.sendTo(h, { kind: CommandKind.NewSession, name });
}

export function selectSession(this v: WorkspaceView, at: HostSession): void {
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	v.showHost(h);
	v.sendTo(h, { kind: CommandKind.SelectSession, session: at.session });
}

export function renameSession(
	this v: WorkspaceView,
	at: HostSession,
	name: string,
): void {
	const h = v.hostOf(at.host);
	if (h === null) { return; }
	v.sendTo(h, { kind: CommandKind.RenameSession, session: at.session, name });
}

export function syncSession(this v: WorkspaceView, at: HostSession): void {
	const h = v.hostOf(at.host);
	const session = h?.w.sessionWith(at.session) ?? null;
	if (h === null || session === null) { return; }
	const context = firstContext(session, h.w.tabs, h.contexts);
	if (context === null || context.upstream == "" || context.syncing) { return; }
	const link = h.link;
	if (link === null || !tracksUpstream(link.version)) {
		v.focusedModel()?.notify(
			`${h.displayName()} cannot sync ${context.branch}: ` +
				"its server is older than protocol 10 or not attached",
		);
		return;
	}
	link.send({ kind: MessageKind.Sync, pane: context.pane });
}
