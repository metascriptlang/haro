import {
	Accessor,
	untrack,
} from "../../../../../../neon/src/core/signal";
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
} from "../../../../../../neon/src/components/primitives";
import {
	AppCommand,
	AppCommandKind,
	BODY_STYLE,
	CellMetrics,
	CellText,
	DIALOG_BORDER,
	DIALOG_CARD,
	DIALOG_GAP,
	DIALOG_PADDING,
	DIALOG_WELL,
	DIM_STYLE,
	DialogActions,
	DialogCard,
	HaroSurface,
	HostAsk,
	HostChoice,
	HostDialogView,
	HostId,
	ModalLayer,
	TITLE_STYLE,
} from "../../../../surface/surface";

const DIALOG_COLS: int32 = 48;
const PICK_TITLE = "New tab on host";
const ADD_TITLE = "Add remote host";
const FORGET_TITLE = "Remove remote host";
const ADDRESS_HINT = "an ssh alias, user@host or tailnet name";

function choiceText(c: HostChoice, picked: boolean): string {
	const named = `${picked ? ">" : " "} ${c.label}`;
	return c.state == "" ? named : `${named} (${c.state})`;
}

function DialogText(props: {
	metrics: CellMetrics;
	text: Accessor<string>;
	look: Accessor<Style>;
}): NeonNode {
	return <CellText metrics={props.metrics}
		spans={[{ text: props.text(), style: props.look() }]} widths={[]} />;
}

interface HostCardProps {
	dialog: Accessor<HostDialogView>;
	metrics: CellMetrics;
	run: (command: AppCommand) => void;
}

function HostPickCard(props: HostCardProps): NeonNode {
	const d = props.dialog;
	const choose = (choice: HostChoice): void => {
		props.run({ kind: AppCommandKind.ChooseHost, host: choice.id as HostId });
	};
	const step = (by: int32): void => {
		props.run({ kind: AppCommandKind.StepHostChoice, by: by });
	};
	const key = (e: NeonEvent): void => {
		match (e.code) {
			"ArrowUp" => { step(-1); },
			"ArrowDown" => { step(1); },
			"Enter" | "NumpadEnter" => {
				const shown = d();
				if (shown.choices.length > 0) { choose(shown.choices[shown.picked]); }
			},
			"Escape" => {
				props.run({ kind: AppCommandKind.DismissHostDialog });
			},
			_ => {},
		}
	};
	return <DialogCard cols={DIALOG_COLS} metrics={props.metrics}
		onKeyDown={key}>
		<DialogText metrics={props.metrics} look={TITLE_STYLE}
			text={d().ask == HostAsk.Forget ? FORGET_TITLE : PICK_TITLE} />
		<For each={d().choices} keyed={(c: HostChoice): number => c.id}>
			{(c: Accessor<HostChoice>): NeonNode => <View
				onPointerDown={(e: NeonEvent): void => { choose(c()); }}>
				<DialogText metrics={props.metrics}
					look={c().state == "" ? BODY_STYLE : DIM_STYLE}
					text={choiceText(c(), d().choices[d().picked]?.id == c().id)} />
			</View>}
		</For>
	</DialogCard>;
}

function HostAddCard(props: HostCardProps): NeonNode {
	const d = props.dialog;
	const m = props.metrics;
	let addressField: TextInputHandle | null = null;
	const add = (): void => {
		props.run({ kind: AppCommandKind.SubmitHost, label: d().label,
			address: d().address });
	};
	const close = (): void => {
		props.run({ kind: AppCommandKind.DismissHostDialog });
	};
	const field: Style = untrack((): Style => ({
		backgroundColor: DIALOG_WELL,
		color: BODY_STYLE.color,
		fontFamily: m.fontFamily(),
		fontSize: m.fontSize(),
		height: m.rowHeight() + 8,
		paddingLeft: 4,
	}));
	return <View
		style={{
			backgroundColor: DIALOG_CARD, padding: DIALOG_PADDING,
			gap: DIALOG_GAP, borderWidth: 1, borderColor: DIALOG_BORDER,
			width: DIALOG_COLS * m.cellWidth() + 2 * DIALOG_PADDING + 2,
		}}
		onKeyDown={(e: NeonEvent): void => {
			if (e.code == "Escape") { close(); }
		}}>
		<DialogText metrics={m} look={TITLE_STYLE} text={ADD_TITLE} />
		<DialogText metrics={m} look={DIM_STYLE} text="Label" />
		<TextInput
			style={field}
			ref={(handle: TextInputHandle): void => {
				onSettled((): Cleanup | null => { handle.focus(); return null; });
			}}
			value={d().label}
			onChangeText={(text: string): void => {
				props.run({ kind: AppCommandKind.EditHostLabel, label: text });
			}}
			onSubmitEditing={(e: NeonEvent): void => { addressField?.focus(); }}
		/>
		<DialogText metrics={m} look={DIM_STYLE}
			text={`Address: ${ADDRESS_HINT}`} />
		<TextInput
			style={field}
			ref={(handle: TextInputHandle): void => { addressField = handle; }}
			value={d().address}
			onChangeText={(text: string): void => {
				props.run({ kind: AppCommandKind.EditHostAddress, address: text });
			}}
			blurOnSubmit={false}
			onSubmitEditing={(e: NeonEvent): void => { add(); }}
		/>
		<Show when={d().error != ""}>
			<DialogText metrics={m} look={TITLE_STYLE} text={d().error} />
		</Show>
		<DialogActions cancel="Cancel" confirm="Add" buttonRadius={0} metrics={m}
			onCancel={close} onConfirm={add} />
	</View>;
}

export function HostDialog(props: { haro: HaroSurface }): NeonNode {
	const h = props.haro;
	const run = (command: AppCommand): void => { h.run(command); };
	const ask = (): HostAsk => h.hostDialog().ask;
	return <Show when={ask() != HostAsk.Closed}>
		<ModalLayer>
			<Show when={ask() == HostAsk.Pick || ask() == HostAsk.Forget}>
				<HostPickCard dialog={h.hostDialog} metrics={h.metrics} run={run} />
			</Show>
			<Show when={ask() == HostAsk.Add}>
				<HostAddCard dialog={h.hostDialog} metrics={h.metrics} run={run} />
			</Show>
		</ModalLayer>
	</Show>;
}

test "a host choice shows its label, its state when it is not connected, and the pick mark" {
	assert choiceText({ id: 0, label: "local", state: "" }, true) == "> local";
	assert choiceText({ id: 1, label: "build", state: "offline" }, false) ==
		"  build (offline)";
}
