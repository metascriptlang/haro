import {
	LayoutTweak,
	hideLayoutNode,
	resizeLayoutNode,
	selectLayoutChild,
} from "../../surface/viewLayout";
import { keep } from "./layoutTweaksModel";
import { redraw } from "./redraw";
import { WorkspaceView } from "./view";

function keepTweaks(
	this v: WorkspaceView,
	command: string,
	changed: Result<LayoutTweak[], string>,
): void {
	if (!changed.ok) {
		v.host.report.note(`${command}: ${changed.error}`);
		return;
	}
	v.layoutTweaks.keep(changed.value);
	v.redraw();
}

export function toggleLayoutNode(this v: WorkspaceView, id: string): void {
	const tweaks = v.layoutTweaks.all();
	const changed = hideLayoutNode(v.app.layoutRoot(), tweaks, id, null);
	v.keepTweaks("layout.toggle", changed);
}

export function showLayoutNode(
	this v: WorkspaceView,
	id: string,
	shown: boolean,
): void {
	const tweaks = v.layoutTweaks.all();
	const changed = hideLayoutNode(v.app.layoutRoot(), tweaks, id, !shown);
	v.keepTweaks(shown ? "layout.show" : "layout.hide", changed);
}

export function showStackChild(
	this v: WorkspaceView,
	stack: string,
	child: string,
): void {
	const tweaks = v.layoutTweaks.all();
	const changed = selectLayoutChild(v.app.layoutRoot(), tweaks, stack, child);
	v.keepTweaks("layout.select", changed);
}

export function setLayoutSize(
	this v: WorkspaceView,
	id: string,
	px: float64 | null,
	weight: float64 | null,
): void {
	const tweaks = v.layoutTweaks.all();
	const changed = resizeLayoutNode(v.app.layoutRoot(), tweaks, id, px, weight);
	v.keepTweaks("layout.resize", changed);
}
