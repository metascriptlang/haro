import { actionNamed, actionNames } from "../input/bindings";
import { Step, Unit } from "../select/select";
import { HostId, HostPane } from "../workspace/hosted";
import { Axis, PaneId, SessionId, TabId } from "../workspace/tree";
import {
	AppCommand, AppCommandKind, CommandEntry, commandOf, paneCommandOf,
	viewCommandNamed,
} from "./command";
import {
	FORMS,
	Parameter,
	SIDE_BY_SIDE,
	STACKED,
	STEP_WORDS,
	StepWord,
	UNIT_WORDS,
	UnitWord,
	commandForm,
	parameterName,
	usage,
} from "./grammar";

struct Arguments {
	host: int32;
	pane: int32;
	target: int32;
	tab: int32;
	session: int32;
	row: int32;
	col: int32;
	by: int32;
	text: string;
	name: string;
	axis: Axis;
	unit: Unit;
	step: Step;
}

const NO_ARGUMENTS: Arguments = {
	host: 0,
	pane: 0,
	target: 0,
	tab: 0,
	session: 0,
	row: 0,
	col: 0,
	by: 0,
	text: "",
	name: "",
	axis: Axis.SideBySide,
	unit: Unit.Cell,
	step: Step.Left,
};

function namedCommand(name: string): AppCommand | null {
	if (name == "new_session") {
		return { kind: AppCommandKind.NewSession, host: null, name: null };
	}
	const action = actionNamed(name);
	return action === null ? null : (commandOf(action) ?? paneCommandOf(action));
}

function minimumOf(parameter: Parameter): int64 {
	return match (parameter) {
		Parameter.By => -2147483648,
		Parameter.Host | Parameter.Row | Parameter.Col => 0,
		_ => 1,
	};
}

function decimal(token: string, parameter: Parameter): Result<int32, string> {
	const error =
		`${parameterName(parameter)}: invalid decimal integer "${token}"`;
	const signed = parameter == Parameter.By;
	const negative = signed && token.startsWith("-");
	const start: int32 = negative || (signed && token.startsWith("+")) ? 1 : 0;
	if (start == token.length) { return Result.err(error); }
	const limit: int64 = negative ? 2147483648 : 2147483647;
	let magnitude: int64 = 0;
	for (let i = start; i < token.length; i++) {
		const digit = token.charCodeAt(i) - "0".code;
		if (digit < 0 || digit > 9) { return Result.err(error); }
		magnitude = magnitude * 10 + digit;
		if (magnitude > limit) { return Result.err(error); }
	}
	const value = negative ? -magnitude : magnitude;
	if (value < minimumOf(parameter)) { return Result.err(error); }
	return Result.ok(value as int32);
}

function axisNamed(token: string): Result<Axis, string> {
	return match (token) {
		SIDE_BY_SIDE => Result.ok(Axis.SideBySide),
		STACKED => Result.ok(Axis.Stacked),
		_ => Result.err(`Expected ${parameterName(Parameter.Axis)}`),
	};
}

function unitNamed(token: string): Result<Unit, string> {
	const found = UNIT_WORDS.find((w: UnitWord): boolean => w.word == token);
	if (found === undefined) {
		return Result.err(
			`Expected ${parameterName(Parameter.Unit)}, not "${token}"`,
		);
	}
	return Result.ok(found.unit);
}

function stepNamed(token: string): Result<Step, string> {
	const found = STEP_WORDS.find((w: StepWord): boolean => w.word == token);
	if (found === undefined) {
		return Result.err(
			`Expected ${parameterName(Parameter.Step)}, not "${token}"`,
		);
	}
	return Result.ok(found.step);
}

function readArgument(
	ref a: Arguments,
	parameter: Parameter,
	token: string,
): Result<void, string> {
	match (parameter) {
		Parameter.Host => { a.host = try decimal(token, parameter); },
		Parameter.Pane => { a.pane = try decimal(token, parameter); },
		Parameter.Target => { a.target = try decimal(token, parameter); },
		Parameter.Tab => { a.tab = try decimal(token, parameter); },
		Parameter.Session => { a.session = try decimal(token, parameter); },
		Parameter.Row => { a.row = try decimal(token, parameter); },
		Parameter.Col => { a.col = try decimal(token, parameter); },
		Parameter.By => { a.by = try decimal(token, parameter); },
		Parameter.Axis => { a.axis = try axisNamed(token); },
		Parameter.Unit => { a.unit = try unitNamed(token); },
		Parameter.Step => { a.step = try stepNamed(token); },
		Parameter.Name => {
			if (token.trim() == "") { return Result.err("Expected a session name"); }
			a.name = token;
		},
		Parameter.Text => {
			if (token == "") { return Result.err("Expected nonempty TEXT"); }
			a.text = token;
		},
	}
	return Result.ok(null);
}

function commandWith(
	kind: AppCommandKind,
	a: Arguments,
): Result<AppCommand, string> {
	const host = a.host as HostId;
	const pane: HostPane = { host, pane: a.pane as PaneId };
	return match (kind) {
		AppCommandKind.NewSession => Result.ok({
			kind: AppCommandKind.NewSession, host, name: null,
		}),
		AppCommandKind.SelectSession => Result.ok({
			kind: AppCommandKind.SelectSession,
			session: { host, session: a.session as SessionId },
		}),
		AppCommandKind.RenameSession => Result.ok({
			kind: AppCommandKind.RenameSession,
			session: { host, session: a.session as SessionId },
			name: a.name,
		}),
		AppCommandKind.NewTab => Result.ok({
			kind: AppCommandKind.NewTab, host,
		}),
		AppCommandKind.ClosePane => Result.ok({
			kind: AppCommandKind.ClosePane, pane,
		}),
		AppCommandKind.FocusPane => Result.ok({
			kind: AppCommandKind.FocusPane, pane,
		}),
		AppCommandKind.SwapPanes => a.pane == a.target ?
			Result.err("Expected PANE and TARGET to differ") :
			Result.ok({
				kind: AppCommandKind.SwapPanes, pane, target: a.target as PaneId,
			}),
		AppCommandKind.SendText => Result.ok({
			kind: AppCommandKind.SendText, pane, text: a.text,
		}),
		AppCommandKind.SelectAt => Result.ok({
			kind: AppCommandKind.SelectAt,
			pane,
			row: a.row,
			col: a.col,
			unit: a.unit,
		}),
		AppCommandKind.SelectAtCursor => Result.ok({
			kind: AppCommandKind.SelectAtCursor, pane, unit: a.unit,
		}),
		AppCommandKind.AdjustSelection => Result.ok({
			kind: AppCommandKind.AdjustSelection, pane, step: a.step,
		}),
		AppCommandKind.ClearSelection => Result.ok({
			kind: AppCommandKind.ClearSelection, pane,
		}),
		AppCommandKind.SelectTab => Result.ok({
			kind: AppCommandKind.SelectTab, tab: { host, tab: a.tab as TabId },
		}),
		AppCommandKind.MoveDivider => Result.ok({
			kind: AppCommandKind.MoveDivider,
			host,
			pane: a.pane as PaneId,
			axis: a.axis,
			by: a.by,
		}),
		_ => Result.err(`${kind.toString()} has no parameterized form`),
	};
}

export function parseDo(args: string[]): Result<AppCommand, string> {
	if (args.length == 0) { return Result.err("Expected a window command"); }
	const name = args[0];
	const toView = try viewCommandNamed(name);
	if (toView !== null) {
		return args.length == 1 ? Result.ok(toView) :
			Result.err(`"${name}" takes no arguments`);
	}
	const command = namedCommand(name);
	if (args.length == 1 && command !== null) { return Result.ok(command); }
	const form = commandForm(name);
	if (form === null) {
		return Result.err(command !== null ?
			`"${name}" takes no arguments` : `"${name}" is not a window command`);
	}
	if (args.length != form.parameters.length + 1) {
		return Result.err(`Expected ${usage(form)}`);
	}
	let given = NO_ARGUMENTS;
	for (let i: int32 = 0; i < form.parameters.length; i++) {
		try readArgument(given, form.parameters[i], args[i + 1]);
	}
	return commandWith(form.kind, given);
}

export function commandCatalog(): CommandEntry[] {
	const entries: CommandEntry[] = [];
	for (const form of FORMS) {
		entries.push({
			name: form.name,
			args: form.parameters.map(parameterName),
			optional: form.optional,
		});
	}
	for (const name of actionNames().split(", ")) {
		if (commandForm(name) === null && namedCommand(name) !== null) {
			entries.push({ name: name, args: [], optional: false });
		}
	}
	return entries;
}

const UNITS = UNIT_WORDS.map((w: UnitWord): string => w.word).join(", ");
const STEPS = STEP_WORDS.map((w: StepWord): string => w.word).join(", ");

const OPERAND_HELP = "HOST: decimal digits, 0..2147483647.\n" +
	"PANE, TARGET, TAB and SESSION: decimal digits, 1..2147483647.\n" +
	"TEXT: one nonempty argument, typed into the pane as if typed " +
	"(quote text containing spaces).\n" +
	"ROW and COL: decimal digits, 0..2147483647; rows count from the oldest " +
	"retained history through the active screen.\n" +
	`unit: ${UNITS}; select replaces the pane's selection by that unit.\n` +
	`direction: ${STEPS}; adjust_selection moves the moving end one step.\n` +
	"NAME: one nonempty argument (quote names containing spaces).\n" +
	"VIEW.COMMAND: delivers COMMAND to nextCommand() of the views.ms view " +
	"registered as VIEW.\n" +
	"BY: decimal digits with optional + or -, -2147483648..2147483647.\n" +
	"Leading zeroes are accepted. Brackets mark optional arguments.\n" +
	"Omitted new_session, new_tab and close_pane targets remain unspecified.\n";

export function commandHelp(): string {
	let help = "Window command grammar:\n";
	for (const form of FORMS) { help += `  ${usage(form)}\n`; }
	help += "No-argument window commands:\n";
	for (const entry of commandCatalog()) {
		if (entry.args.length == 0) { help += `  ${entry.name}\n`; }
	}
	return help + OPERAND_HELP;
}
