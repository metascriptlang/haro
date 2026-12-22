import { Step, Unit } from "../select/select";
import { AppCommandKind } from "./command";

export enum Parameter {
	Host,
	Pane,
	Target,
	Text,
	Row,
	Col,
	Unit,
	Step,
	Tab,
	Axis,
	By,
	Session,
	Name,
}

export struct CommandForm {
	name: string;
	kind: AppCommandKind;
	parameters: Vec<Parameter>;
	optional: boolean;
}

export const SIDE_BY_SIDE = "side_by_side";
export const STACKED = "stacked";

export struct UnitWord {
	word: string;
	unit: Unit;
}

export struct StepWord {
	word: string;
	step: Step;
}

export const UNIT_WORDS: Readonly<Vec<UnitWord>> = [
	{ word: "cell", unit: Unit.Cell },
	{ word: "word", unit: Unit.Word },
	{ word: "line", unit: Unit.Line },
];

export const STEP_WORDS: Readonly<Vec<StepWord>> = [
	{ word: "left", step: Step.Left },
	{ word: "right", step: Step.Right },
	{ word: "up", step: Step.Up },
	{ word: "down", step: Step.Down },
	{ word: "page_up", step: Step.PageUp },
	{ word: "page_down", step: Step.PageDown },
	{ word: "home", step: Step.Home },
	{ word: "end", step: Step.End },
	{ word: "line_start", step: Step.LineStart },
	{ word: "line_end", step: Step.LineEnd },
];

export const FORMS: Readonly<Vec<CommandForm>> = [
	{
		name: "new_session",
		kind: AppCommandKind.NewSession,
		parameters: [Parameter.Host],
		optional: true,
	},
	{
		name: "select_session",
		kind: AppCommandKind.SelectSession,
		parameters: [Parameter.Host, Parameter.Session],
		optional: false,
	},
	{
		name: "rename_session",
		kind: AppCommandKind.RenameSession,
		parameters: [Parameter.Host, Parameter.Session, Parameter.Name],
		optional: false,
	},
	{
		name: "new_tab",
		kind: AppCommandKind.NewTab,
		parameters: [Parameter.Host],
		optional: true,
	},
	{
		name: "close_pane",
		kind: AppCommandKind.ClosePane,
		parameters: [Parameter.Host, Parameter.Pane],
		optional: true,
	},
	{
		name: "focus_pane",
		kind: AppCommandKind.FocusPane,
		parameters: [Parameter.Host, Parameter.Pane],
		optional: false,
	},
	{
		name: "swap_panes",
		kind: AppCommandKind.SwapPanes,
		parameters: [Parameter.Host, Parameter.Pane, Parameter.Target],
		optional: false,
	},
	{
		name: "send_text",
		kind: AppCommandKind.SendText,
		parameters: [Parameter.Host, Parameter.Pane, Parameter.Text],
		optional: false,
	},
	{
		name: "select",
		kind: AppCommandKind.SelectAt,
		parameters: [
			Parameter.Host,
			Parameter.Pane,
			Parameter.Row,
			Parameter.Col,
			Parameter.Unit,
		],
		optional: false,
	},
	{
		name: "select_at_cursor",
		kind: AppCommandKind.SelectAtCursor,
		parameters: [Parameter.Host, Parameter.Pane, Parameter.Unit],
		optional: false,
	},
	{
		name: "adjust_selection",
		kind: AppCommandKind.AdjustSelection,
		parameters: [Parameter.Host, Parameter.Pane, Parameter.Step],
		optional: false,
	},
	{
		name: "clear_selection",
		kind: AppCommandKind.ClearSelection,
		parameters: [Parameter.Host, Parameter.Pane],
		optional: false,
	},
	{
		name: "select_tab",
		kind: AppCommandKind.SelectTab,
		parameters: [Parameter.Host, Parameter.Tab],
		optional: false,
	},
	{
		name: "move_divider",
		kind: AppCommandKind.MoveDivider,
		parameters: [
			Parameter.Host,
			Parameter.Pane,
			Parameter.Axis,
			Parameter.By,
		],
		optional: false,
	},
];

export function parameterName(parameter: Parameter): string {
	return match (parameter) {
		Parameter.Host => "HOST",
		Parameter.Pane => "PANE",
		Parameter.Target => "TARGET",
		Parameter.Text => "TEXT",
		Parameter.Row => "ROW",
		Parameter.Col => "COL",
		Parameter.Unit => UNIT_WORDS.map((w: UnitWord): string => w.word).join("|"),
		Parameter.Step => STEP_WORDS.map((w: StepWord): string => w.word).join("|"),
		Parameter.Tab => "TAB",
		Parameter.Axis => `${SIDE_BY_SIDE}|${STACKED}`,
		Parameter.By => "BY",
		Parameter.Session => "SESSION",
		Parameter.Name => "NAME",
	};
}

export function commandForm(name: string): Readonly<CommandForm> | null {
	for (const form of FORMS) {
		if (form.name == name) { return form; }
	}
	return null;
}

export function usage(form: Readonly<CommandForm>): string {
	const parameters = form.parameters.map(parameterName).join(" ");
	return `${form.name} ${form.optional ? `[${parameters}]` : parameters}`;
}
