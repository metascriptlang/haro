import {
	Accessor,
	Setter,
	accessor,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { HostId } from "../../../../workspace/hosted";
import { Placed } from "../../../../workspace/tree";
import { FrameLayout } from "./frameLayout";
import { PaneMenuTarget } from "./paneMenu";

export interface PaneMenuModel {
	visible: Accessor<boolean>;
	target: Accessor<PaneMenuTarget | null>;
	setTarget: Setter<PaneMenuTarget | null>;
}

export function open(this typeof PaneMenuModel): PaneMenuModel {
	const [target, setTarget] = createSignal<PaneMenuTarget | null>(null);
	return {
		visible: accessor((): boolean => target() !== null),
		target,
		setTarget,
	};
}

export function show(this m: PaneMenuModel, target: PaneMenuTarget): void {
	m.setTarget(target);
}

export function dismiss(this m: PaneMenuModel): void {
	m.setTarget(null);
}

export function dismissUnlessShown(
	this m: PaneMenuModel,
	host: HostId,
	f: FrameLayout,
): void {
	const target = m.target();
	if (target === null) { return; }
	const { at } = target;
	const shown =
		at.host == host &&
		f.panes.some((p: Placed): boolean => p.pane.id == at.pane);
	if (!shown) { m.dismiss(); }
}
