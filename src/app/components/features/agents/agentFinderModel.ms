import {
	Accessor,
	Setter,
	accessor,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import { AgentFinderView } from "../../../../surface/surface";
import { steppedPick } from "../hosts/hostDialogModel";

export interface AgentFinderModel {
	visible: Accessor<boolean>;
	finding: Accessor<AgentFinderView | null>;
	setFinding: Setter<AgentFinderView | null>;
}

export function open(this typeof AgentFinderModel): AgentFinderModel {
	const [finding, setFinding] = createSignal<AgentFinderView | null>(null);
	return {
		visible: accessor((): boolean => finding() !== null),
		finding,
		setFinding,
	};
}

export function show(this f: AgentFinderModel, picked: int32): void {
	f.setFinding({ filter: "", picked });
}

export function dismiss(this f: AgentFinderModel): void {
	f.setFinding(null);
}

export function filterBy(this f: AgentFinderModel, filter: string): void {
	if (f.visible()) { f.setFinding({ filter, picked: 0 }); }
}

export function step(this f: AgentFinderModel, by: int32, count: int32): void {
	const now = f.finding();
	if (now === null) { return; }
	f.setFinding({ ...now, picked: steppedPick(now.picked, by, count) });
}
