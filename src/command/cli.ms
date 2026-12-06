import { actionNamed, actionNames } from "../input/bindings";
import { HostId } from "../workspace/hosted";
import { Axis, PaneId, SessionId, TabId } from "../workspace/tree";
import { AppCommand, AppCommandKind, CommandEntry, commandOf, paneCommandOf } from "./command";

enum Parameter {
	Host,
	Pane,
	Target,
	Text,
	Tab,
	Axis,
	By,
	Session,
	Name,
}

struct CommandForm {
	name: string;
	kind: AppCommandKind;
	parameters: Vec<Parameter>;
	optional: boolean;
}

const SIDE_BY_SIDE = "side_by_side";
const STACKED = "stacked";

const FORMS: Readonly<Vec<CommandForm>> = [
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

function parameterName(parameter: Parameter): string {
	return match (parameter) {
		Parameter.Host => "HOST",
		Parameter.Pane => "PANE",
		Parameter.Target => "TARGET",
		Parameter.Text => "TEXT",
		Parameter.Tab => "TAB",
		Parameter.Axis => `${SIDE_BY_SIDE}|${STACKED}`,
		Parameter.By => "BY",
		Parameter.Session => "SESSION",
		Parameter.Name => "NAME",
	};
}

function commandForm(name: string): Readonly<CommandForm> | null {
	for (const form of FORMS) {
		if (form.name == name) { return form; }
	}
	return null;
}

function usage(form: Readonly<CommandForm>): string {
	const parameters = form.parameters.map(parameterName).join(" ");
	return form.name + " " +
		(form.optional ? `[${parameters}]` : parameters);
}

function namedCommand(name: string): AppCommand | null {
	if (name == "new_session") {
		return { kind: AppCommandKind.NewSession, host: null, name: null };
	}
	const action = actionNamed(name);
	return action === null ? null : (commandOf(action) ?? paneCommandOf(action));
}

function decimal(token: string, parameter: Parameter): Result<int32, string> {
	const signed = parameter == Parameter.By;
	const minimum: int64 = signed ? -2147483648 :
		(parameter == Parameter.Host ? 0 : 1);
	let start: int32 = 0;
	let negative = false;
	if (signed && (token.startsWith("-") || token.startsWith("+"))) {
		negative = token.startsWith("-");
		start = 1;
	}
	const error =
		`${parameterName(parameter)}: invalid decimal integer "${token}"`;
	if (start == token.length) { return Result.err(error); }
	const limit: int64 = negative ? 2147483648 : 2147483647;
	let value: int64 = 0;
	for (let i = start; i < token.length; i++) {
		const digit = token.charCodeAt(i) - "0".code;
		if (digit < 0 || digit > 9) { return Result.err(error); }
		value = value * 10 + digit;
		if (value > limit) { return Result.err(error); }
	}
	if (negative) { value = -value; }
	if (value < minimum) { return Result.err(error); }
	return Result.ok(value as int32);
}

export function parseDo(args: string[]): Result<AppCommand, string> {
	if (args.length == 0) { return Result.err("Expected a window command"); }
	const name = args[0];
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
	let host: int32 = 0;
	let pane: int32 = 0;
	let target: int32 = 0;
	let text = "";
	let tab: int32 = 0;
	let session: int32 = 0;
	let sessionName = "";
	let axis = Axis.SideBySide;
	let by: int32 = 0;
	for (let i: int32 = 0; i < form.parameters.length; i++) {
		const parameter = form.parameters[i];
		const token = args[i + 1];
		if (parameter == Parameter.Axis) {
			if (token == SIDE_BY_SIDE) { axis = Axis.SideBySide; }
			else if (token == STACKED) { axis = Axis.Stacked; }
			else { return Result.err(`Expected ${parameterName(parameter)}`); }
			continue;
		}
		if (parameter == Parameter.Name) {
			if (token.trim() == "") { return Result.err("Expected a session name"); }
			sessionName = token;
			continue;
		}
		if (parameter == Parameter.Text) {
			if (token == "") { return Result.err("Expected nonempty TEXT"); }
			text = token;
			continue;
		}
		const parsed = decimal(token, parameter);
		if (!parsed.ok) { return Result.err(parsed.error); }
		match (parameter) {
			Parameter.Host => { host = parsed.value; },
			Parameter.Pane => { pane = parsed.value; },
			Parameter.Target => { target = parsed.value; },
			Parameter.Tab => { tab = parsed.value; },
			Parameter.By => { by = parsed.value; },
			Parameter.Session => { session = parsed.value; },
			Parameter.Axis | Parameter.Name | Parameter.Text => {},
		}
	}
	return match (form.kind) {
		AppCommandKind.NewSession => Result.ok({
			kind: AppCommandKind.NewSession, host: host as HostId, name: null,
		}),
		AppCommandKind.SelectSession => Result.ok({
			kind: AppCommandKind.SelectSession,
			session: { host: host as HostId, session: session as SessionId },
		}),
		AppCommandKind.RenameSession => Result.ok({
			kind: AppCommandKind.RenameSession,
			session: { host: host as HostId, session: session as SessionId },
			name: sessionName,
		}),
		AppCommandKind.NewTab => Result.ok({
			kind: AppCommandKind.NewTab,
			host: host as HostId,
		}),
		AppCommandKind.ClosePane => Result.ok({
			kind: AppCommandKind.ClosePane,
			pane: { host: host as HostId, pane: pane as PaneId },
		}),
		AppCommandKind.FocusPane => Result.ok({
			kind: AppCommandKind.FocusPane,
			pane: { host: host as HostId, pane: pane as PaneId },
		}),
		AppCommandKind.SwapPanes => pane == target ?
			Result.err("Expected PANE and TARGET to differ") :
			Result.ok({
				kind: AppCommandKind.SwapPanes,
				pane: { host: host as HostId, pane: pane as PaneId },
				target: target as PaneId,
			}),
		AppCommandKind.SendText => Result.ok({
			kind: AppCommandKind.SendText,
			pane: { host: host as HostId, pane: pane as PaneId },
			text: text,
		}),
		AppCommandKind.SelectTab => Result.ok({
			kind: AppCommandKind.SelectTab,
			tab: { host: host as HostId, tab: tab as TabId },
		}),
		AppCommandKind.MoveDivider => Result.ok({
			kind: AppCommandKind.MoveDivider,
			host: host as HostId,
			pane: pane as PaneId,
			axis: axis,
			by: by,
		}),
		_ => Result.err(`"${name}" has no parameterized form`),
	};
}

export function commandCatalog(): CommandEntry[] {
	const entries: CommandEntry[] = [];
	for (const form of FORMS) {
		entries.push({ name: form.name, args: form.parameters.map(parameterName), optional: form.optional });
	}
	for (const name of actionNames().split(", ")) {
		if (commandForm(name) === null && namedCommand(name) !== null) {
			entries.push({ name: name, args: [], optional: false });
		}
	}
	return entries;
}

export function commandHelp(): string {
	let help = "Window command grammar:\n";
	for (const form of FORMS) { help += `  ${usage(form)}\n`; }
	help += "No-argument window commands:\n";
	for (const entry of commandCatalog()) {
		if (entry.args.length == 0) { help += `  ${entry.name}\n`; }
	}
	help += "HOST: decimal digits, 0..2147483647.\n";
	help += "PANE, TARGET, TAB and SESSION: decimal digits, 1..2147483647.\n";
	help += "TEXT: one nonempty argument, typed into the pane as if typed (quote text containing spaces).\n";
	help += "NAME: one nonempty argument (quote names containing spaces).\n";
	help += "BY: decimal digits with optional + or -, -2147483648..2147483647.\n";
	help += "Leading zeroes are accepted. Brackets mark optional arguments.\n";
	help += "Omitted new_session, new_tab and close_pane targets remain unspecified.\n";
	return help;
}
