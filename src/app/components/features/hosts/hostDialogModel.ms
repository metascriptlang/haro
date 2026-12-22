import {
	Accessor,
	Setter,
	createSignal,
} from "../../../../../../neon/src/core/signal";
import {
	HostAsk,
	HostChoice,
	HostDialogView,
} from "../../../../surface/surface";
export { HostAsk, HostChoice } from "../../../../surface/surface";

export interface HostDialogModel {
	ask: Accessor<HostAsk>;
	setAsk: Setter<HostAsk>;
	choices: Accessor<HostChoice[]>;
	setChoices: Setter<HostChoice[]>;
	picked: Accessor<int32>;
	setPicked: Setter<int32>;
	error: Accessor<string>;
	setError: Setter<string>;
	label: Accessor<string>;
	setLabel: Setter<string>;
	address: Accessor<string>;
	setAddress: Setter<string>;
}

export function open(this typeof HostDialogModel): HostDialogModel {
	const [ask, setAsk] = createSignal<HostAsk>(HostAsk.Closed);
	const [choices, setChoices] = createSignal<HostChoice[]>([]);
	const [picked, setPicked] = createSignal<int32>(0);
	const [error, setError] = createSignal<string>("");
	const [label, setLabel] = createSignal<string>("");
	const [address, setAddress] = createSignal<string>("");
	return {
		ask: ask, setAsk: setAsk, choices: choices, setChoices: setChoices,
		picked: picked, setPicked: setPicked, error: error, setError: setError,
		label: label, setLabel: setLabel, address: address, setAddress: setAddress,
	};
}

export function visible(this d: HostDialogModel): boolean {
	return d.ask() != HostAsk.Closed;
}

export function askPick(this d: HostDialogModel, choices: HostChoice[]): void {
	d.setChoices(choices);
	d.setPicked(0);
	d.setAsk(HostAsk.Pick);
}

export function askForget(
	this d: HostDialogModel,
	choices: HostChoice[],
): void {
	d.askPick(choices);
	d.setAsk(HostAsk.Forget);
}

export function askAdd(this d: HostDialogModel): void {
	d.setLabel("");
	d.setAddress("");
	d.setError("");
	d.setAsk(HostAsk.Add);
}

export function editLabel(this d: HostDialogModel, label: string): void {
	if (d.ask() == HostAsk.Add) { d.setLabel(label); }
}

export function editAddress(this d: HostDialogModel, address: string): void {
	if (d.ask() == HostAsk.Add) { d.setAddress(address); }
}

export function refuse(this d: HostDialogModel, why: string): void {
	d.setError(why);
}

export function accept(this d: HostDialogModel): void {
	d.setError("");
	d.shut();
}

export function shut(this d: HostDialogModel): void {
	d.setAsk(HostAsk.Closed);
}

export function steppedPick(picked: int32, by: int32, count: int32): int32 {
	if (count <= 0) { return 0; }
	return (((picked + by) % count) + count) % count;
}

export function step(this d: HostDialogModel, by: int32): void {
	if (d.ask() != HostAsk.Pick && d.ask() != HostAsk.Forget) { return; }
	d.setPicked(steppedPick(d.picked(), by, d.choices().length as int32));
}

export function hostDialogView(this d: HostDialogModel): HostDialogView {
	return {
		ask: d.ask(),
		choices: d.choices().map((c: HostChoice): HostChoice => ({ ...c })),
		picked: d.picked(), error: d.error(),
		label: d.label(), address: d.address(),
	};
}

test "the pick moves up and down and wraps at either end" {
	assert steppedPick(0, 1, 3) == 1;
	assert steppedPick(2, 1, 3) == 0;
	assert steppedPick(0, -1, 3) == 2;
	assert steppedPick(0, 1, 0) == 0;
}
