import { flush } from "../../../../neon/src/core/runtime";
import { RemoteHost } from "../../config/config";
import { HostId } from "../../workspace/hosted";
import { notify } from "../components/features/terminal/paneModel";
import {
	HostAsk,
	HostChoice,
	askAdd,
	askForget,
	askPick,
	shut,
	steppedPick,
} from "../components/features/hosts/hostDialogModel";
import { addHost, removeHost } from "./hostList";
import { LinkedHost, displayName, stateText } from "./linkedHost";
import { giveKeyboardToPane } from "./redraw";
import { newTabOn } from "./tabCommands";
import { WorkspaceView, focusedModel } from "./view";

function hostChoices(this v: WorkspaceView): HostChoice[] {
	return v.hosts.map(
		(h: LinkedHost): HostChoice => ({
			id: h.id as int32,
			label: h.displayName(),
			state: h.stateText(),
		}),
	);
}

export function askHost(this v: WorkspaceView): void {
	v.hostDialog.askPick(v.hostChoices());
	flush();
}

export function askNewHost(this v: WorkspaceView): void {
	v.hostDialog.askAdd();
	flush();
}

export function askRemoveHost(this v: WorkspaceView): void {
	const choices = v
		.hostChoices()
		.filter((c: HostChoice): boolean =>
			v.kept.some((k: RemoteHost): boolean => k.label == c.label),
		);
	if (choices.length == 0) {
		v.focusedModel()?.notify(
			"No remote host added from the File menu is kept; " +
				"hosts in config.ms leave by editing it.",
		);
		return;
	}
	v.hostDialog.askForget(choices);
	flush();
}

export function shutHostDialog(this v: WorkspaceView): void {
	v.hostDialog.shut();
	flush();
	v.giveKeyboardToPane();
}

export function chooseHost(this v: WorkspaceView, id: HostId): void {
	const forgetting = v.hostDialog.ask() == HostAsk.Forget;
	v.shutHostDialog();
	if (forgetting) {
		const _removed = v.removeHost(id);
	} else {
		v.newTabOn(id);
	}
}

export function submitHost(
	this v: WorkspaceView,
	label: string,
	address: string,
): void {
	const added = v.addHost(label, address);
	if (!added.ok) {
		v.hostDialog.setError(added.error);
		return;
	}
	v.hostDialog.setError("");
	v.shutHostDialog();
}

export function stepHostChoice(this v: WorkspaceView, by: int32): void {
	const d = v.hostDialog;
	if (d.ask() != HostAsk.Pick && d.ask() != HostAsk.Forget) { return; }
	const count = d.choices().length as int32;
	d.setPicked(steppedPick(d.picked(), by, count));
}

export function editHostLabel(this v: WorkspaceView, label: string): void {
	if (v.hostDialog.ask() == HostAsk.Add) { v.hostDialog.setLabel(label); }
}

export function editHostAddress(this v: WorkspaceView, address: string): void {
	if (v.hostDialog.ask() == HostAsk.Add) { v.hostDialog.setAddress(address); }
}
