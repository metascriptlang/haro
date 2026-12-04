import { Accessor, Setter, createSignal, untrack } from "../../../../../../neon/src/core/signal";
import { onSettled } from "../../../../../../neon/src/core/effect";
import { Cleanup } from "../../../../../../neon/src/core/types";
import { For, Show } from "../../../../../../neon/src/macros/ui/flow";
import { NeonNode } from "../../../../../../neon/src/render/node";
import { NeonEvent } from "../../../../../../neon/src/render/event";
import { Style } from "../../../../../../neon/src/render/style";
import {
	TextInput,
	TextInputHandle,
	View,
	ViewHandle,
} from "../../../../../../neon/src/components/primitives";
import {
	AppCommandKind, Button, ButtonLook, CellMetrics, CellText, HaroSurface,
	HostAsk, HostChoice, HostDialogView, HostId, ModalLayer,
	BODY_STYLE, DIALOG_BORDER, DIALOG_CARD, DIALOG_GAP,
	DIALOG_PADDING, DIALOG_WELL, DIM_STYLE, PRIMARY_BUTTON,
	SECONDARY_BUTTON, TITLE_STYLE,
} from "../../../../surface/surface";
export { HostAsk, HostChoice } from "../../../../surface/surface";

const DIALOG_COLS: int32 = 48;
const PICK_TITLE = "New tab on host";
const ADD_TITLE = "Add remote host";
const FORGET_TITLE = "Remove remote host";
const ADDRESS_HINT = "an ssh alias, user@host or tailnet name";
const SQUARE_PRIMARY: ButtonLook = { ...PRIMARY_BUTTON, radius: 0 };
const SQUARE_SECONDARY: ButtonLook = { ...SECONDARY_BUTTON, radius: 0 };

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

export function askForget(this d: HostDialogModel, choices: HostChoice[]): void {
	d.askPick(choices);
	d.setAsk(HostAsk.Forget);
}

export function askAdd(this d: HostDialogModel): void {
	d.setLabel("");
	d.setAddress("");
	d.setError("");
	d.setAsk(HostAsk.Add);
}

export function shut(this d: HostDialogModel): void {
	d.setAsk(HostAsk.Closed);
}

export function choiceText(c: HostChoice, picked: boolean): string {
	const mark = picked ? ">" : " ";
	return c.state == "" ? `${mark} ${c.label}` : `${mark} ${c.label} (${c.state})`;
}

export function steppedPick(picked: int32, by: int32, count: int32): int32 {
	if (count <= 0) { return 0; }
	return (((picked + by) % count) + count) % count;
}

function Line(props: { metrics: CellMetrics; text: Accessor<string>; dim: Accessor<boolean> }): NeonNode {
	return <CellText
		metrics={props.metrics}
		spans={[{ text: props.text(), style: props.dim() ? DIM_STYLE : BODY_STYLE }]}
		widths={[]}
	/>;
}

export function hostDialogView(this d: HostDialogModel): HostDialogView {
	const choices = d.choices();
	return {
		ask: d.ask(), choices: choices.map((c: HostChoice): HostChoice => ({ ...c })),
		picked: d.picked(), error: d.error(), label: d.label(), address: d.address(),
	};
}

export function HostDialog(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const d = h.hostDialog;
	const m = h.metrics;
	let addressField: TextInputHandle | null = null;
	const width = (): float64 => (DIALOG_COLS as float64) * m.cellWidth() + 2 * DIALOG_PADDING + 2;
	const pick = (): void => {
		const state = d();
		if (state.choices.length == 0) { return; }
		h.run({ kind: AppCommandKind.ChooseHost, host: state.choices[state.picked].id as HostId });
	};
	const add = (): void => {
		h.run({ kind: AppCommandKind.SubmitHost, label: d().label, address: d().address });
	};
	const close = (): void => { h.run({ kind: AppCommandKind.DismissHostDialog }); };
	const pickKey = (e: NeonEvent): void => {
		match (e.code) {
			"ArrowUp" => { h.run({ kind: AppCommandKind.StepHostChoice, by: -1 }); },
			"ArrowDown" => { h.run({ kind: AppCommandKind.StepHostChoice, by: 1 }); },
			"Enter" | "NumpadEnter" => { pick(); },
			"Escape" => { close(); },
			_ => {},
		}
	};
	const addKey = (e: NeonEvent): void => {
		if (e.code == "Escape") { close(); }
	};
	const card = {
		backgroundColor: DIALOG_CARD,
		padding: DIALOG_PADDING,
		gap: DIALOG_GAP,
		borderWidth: 1,
		borderColor: DIALOG_BORDER,
	};
	const field: Style = untrack((): Style => ({
		backgroundColor: DIALOG_WELL,
		color: BODY_STYLE.color,
		fontFamily: m.fontFamily(),
		fontSize: m.fontSize(),
		height: m.rowHeight() + 8,
		paddingLeft: 4,
	}));
	return <Show when={d().ask != HostAsk.Closed}>
		<ModalLayer>
			<Show when={d().ask == HostAsk.Pick || d().ask == HostAsk.Forget}>
				<View
					style={{ ...card, width: width() }}
					focusable
					ref={(handle: ViewHandle): void => {
						onSettled((): Cleanup | null => { handle.focus(); return null; });
					}}
					onKeyDown={pickKey}>
					<CellText
						metrics={m}
						spans={[{ text: d().ask == HostAsk.Forget ? FORGET_TITLE : PICK_TITLE, style: TITLE_STYLE }]}
						widths={[]}
					/>
					<For each={d().choices} keyed={(c: HostChoice): number => c.id}>
						{(c: Accessor<HostChoice>): NeonNode => <View
							onPointerDown={(e: NeonEvent): void => {
								h.run({ kind: AppCommandKind.ChooseHost, host: c().id as HostId });
							}}>
							<Line
								metrics={m}
								text={choiceText(c(), d().choices[d().picked]?.id == c().id)}
								dim={c().state != ""}
							/>
						</View>}
					</For>
				</View>
			</Show>
			<Show when={d().ask == HostAsk.Add}>
				<View style={{ ...card, width: width() }} onKeyDown={addKey}>
					<CellText metrics={m} spans={[{ text: ADD_TITLE, style: TITLE_STYLE }]} widths={[]} />
					<Line metrics={m} text="Label" dim={true} />
					<TextInput
						style={field}
						ref={(handle: TextInputHandle): void => {
							onSettled((): Cleanup | null => { handle.focus(); return null; });
						}}
						value={d().label}
						onChangeText={(t: string): void => {
							h.run({ kind: AppCommandKind.EditHostLabel, label: t });
						}}
						onSubmitEditing={(e: NeonEvent): void => { addressField?.focus(); }}
					/>
					<Line metrics={m} text={`Address: ${ADDRESS_HINT}`} dim={true} />
					<TextInput
						style={field}
						ref={(h: TextInputHandle): void => { addressField = h; }}
						value={d().address}
						onChangeText={(t: string): void => {
							h.run({ kind: AppCommandKind.EditHostAddress, address: t });
						}}
						onSubmitEditing={(e: NeonEvent): void => { add(); }}
					/>
					<Show when={d().error != ""}>
						<CellText metrics={m} spans={[{ text: d().error, style: TITLE_STYLE }]} widths={[]} />
					</Show>
					<View style={{ flexDirection: "row", justifyContent: "flex-end", gap: DIALOG_GAP }}>
						<Button look={SQUARE_SECONDARY} label="Cancel" metrics={m} onPress={close} />
						<Button look={SQUARE_PRIMARY} label="Add" metrics={m} onPress={add} />
					</View>
				</View>
			</Show>
		</ModalLayer>
	</Show>;
}

test "a host choice shows its label, its state when it is not connected, and the pick mark" {
	assert choiceText({ id: 0, label: "local", state: "" }, true) == "> local";
	assert choiceText({ id: 1, label: "build", state: "offline" }, false) == "  build (offline)";
}

test "the pick moves up and down and wraps at either end" {
	assert steppedPick(0, 1, 3) == 1;
	assert steppedPick(2, 1, 3) == 0;
	assert steppedPick(0, -1, 3) == 2;
	assert steppedPick(0, 1, 0) == 0;
}
