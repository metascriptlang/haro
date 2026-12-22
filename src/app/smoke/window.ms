import { Action } from "../../input/bindings";
import { CellRect, PaneId } from "../../workspace/tree";
import { focusedPane } from "../../workspace/workspace";
import { PaneModel } from "../components/features/terminal/paneModel";
import { paneOf } from "../panes";
import { WorkspaceView, primary, windowAction } from "../workspaceView";
import { Tally, checked, containsText, until } from "./probe";

export function modelOf(v: WorkspaceView, id: int32): PaneModel | null {
	return v.primary().panes.paneOf(id as PaneId)?.model ?? null;
}

export function rectOf(v: WorkspaceView, id: int32): CellRect | null {
	for (const p of v.layout().panes) {
		if (p.pane.id == (id as PaneId)) {
			return p.rect;
		}
	}
	return null;
}

export function focusedId(v: WorkspaceView): int32 {
	const id = v.primary().w.focusedPane();
	return id === null ? -1 : id as int32;
}

export function paneHas(v: WorkspaceView, id: int32, wanted: string): boolean {
	const m = modelOf(v, id);
	return m !== null && m.view.containsText(wanted);
}

export function act(v: WorkspaceView, action: Action): void {
	console.log(`smoke-panes: ${action.toString()}`);
	v.windowAction(action);
}

export async function typedMarker(
	t: Tally,
	v: WorkspaceView,
	id: int32,
	marker: string,
): Promise<void> {
	const m = modelOf(v, id);
	if (m === null) {
		t.checked(false, `pane ${id} is open to type into`);
		return;
	}
	m.io.text(`echo ${marker}\r`, performance.now());
	t.checked(
		await until((): boolean => paneHas(v, id, marker)),
		`pane ${id} shows ${marker}`,
	);
}
