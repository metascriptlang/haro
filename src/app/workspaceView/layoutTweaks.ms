import {
	LayoutTweak,
	hideLayoutNode,
	resizeLayoutNode,
	selectLayoutChild,
} from "../../surface/viewLayout";
import { redraw } from "./redraw";
import { WorkspaceView } from "./view";

const LAYOUT_TWEAKS_KEY = "layout.tweaks";

export function storedTweaks(this v: WorkspaceView): LayoutTweak[] {
	const text = v.store.get(LAYOUT_TWEAKS_KEY);
	if (text === null) { return []; }
	const parsed = JSON.parse<LayoutTweak[]>(text);
	if (!parsed.ok) {
		v.host.report.note(
			`view store: ${LAYOUT_TWEAKS_KEY} is not a list of ` +
				`layout tweaks (${parsed.error}); ignored`,
		);
		return [];
	}
	return parsed.value;
}

function keepTweaks(
	this v: WorkspaceView,
	command: string,
	changed: Result<LayoutTweak[], string>,
): void {
	if (!changed.ok) {
		v.host.report.note(`${command}: ${changed.error}`);
		return;
	}
	v.setLayoutTweaks(changed.value);
	v.store.set(LAYOUT_TWEAKS_KEY, JSON.stringify(changed.value));
	v.redraw();
}

export function toggleLayoutNode(this v: WorkspaceView, id: string): void {
	const changed = hideLayoutNode(v.layoutRoot(), v.layoutTweaks(), id, null);
	v.keepTweaks("layout.toggle", changed);
}

export function showLayoutNode(
	this v: WorkspaceView,
	id: string,
	shown: boolean,
): void {
	const changed = hideLayoutNode(v.layoutRoot(), v.layoutTweaks(), id, !shown);
	v.keepTweaks(shown ? "layout.show" : "layout.hide", changed);
}

export function showStackChild(
	this v: WorkspaceView,
	stack: string,
	child: string,
): void {
	const tweaks = v.layoutTweaks();
	const changed = selectLayoutChild(v.layoutRoot(), tweaks, stack, child);
	v.keepTweaks("layout.select", changed);
}

export function setLayoutSize(
	this v: WorkspaceView,
	id: string,
	px: float64 | null,
	weight: float64 | null,
): void {
	const tweaks = v.layoutTweaks();
	const changed = resizeLayoutNode(v.layoutRoot(), tweaks, id, px, weight);
	v.keepTweaks("layout.resize", changed);
}
