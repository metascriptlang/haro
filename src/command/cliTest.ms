import { actionNamed, actionNames } from "../input/bindings";
import { HostId } from "../workspace/hosted";
import { Axis, PaneId, SessionId, TabId } from "../workspace/tree";
import { Direction } from "../workspace/workspace";
import { Step, Unit } from "../select/select";
import { AppCommand, AppCommandKind, FontChange, commandOf, paneCommandOf } from "./command";
import { commandHelp, parseDo } from "./cli";

function parsed(args: string[]): AppCommand {
	const result = parseDo(args);
	if (!result.ok) { throw new Error(result.error); }
	return result.value;
}

test "parseDo accepts exactly the named actions that map to window or pane commands" {
	for (const name of actionNames().split(", ")) {
		const action = actionNamed(name);
		assert action !== null;
		if (action === null) { continue; }
		const expected = commandOf(action) ?? paneCommandOf(action);
		const result = parseDo([name]);
		if (expected === null) { assert !result.ok, name; }
		else {
			assert result.ok, name;
			if (result.ok) { assert result.value.kind == expected.kind, name; }
		}
		assert !parseDo([name, "extra"]).ok, name;
	}
}

test "parseDo exposes window close and config commands through the same catalog" {
	const names = ["close_window", "open_config", "reload_config"];
	const kinds = ["CloseWindow", "OpenConfig", "ReloadConfig"];
	for (let i: int32 = 0; i < names.length; i++) {
		const command = parsed([names[i]]);
		assert command.kind.toString() == kinds[i];
		assert commandHelp().includes(`  ${names[i]}\n`);
	}
}

test "parseDo preserves font change values" {
	const names = ["increase_font_size", "decrease_font_size", "reset_font_size"];
	const changes = [FontChange.Increase, FontChange.Decrease, FontChange.Reset];
	for (let i: int32 = 0; i < names.length; i++) {
		const command = parsed([names[i]]);
		assert command.kind == AppCommandKind.FontSize;
		if (command.kind == AppCommandKind.FontSize) {
			assert command.change == changes[i];
		}
	}
}

test "parseDo preserves split axes and directional payloads" {
	const right = parsed(["split_right"]);
	const down = parsed(["split_down"]);
	assert right.kind == AppCommandKind.SplitPane;
	assert down.kind == AppCommandKind.SplitPane;
	if (right.kind == AppCommandKind.SplitPane) {
		assert right.axis == Axis.SideBySide;
	}
	if (down.kind == AppCommandKind.SplitPane) {
		assert down.axis == Axis.Stacked && !down.before;
	}
	const left = parsed(["split_left"]);
	const up = parsed(["split_up"]);
	assert left.kind == AppCommandKind.SplitPane && up.kind == AppCommandKind.SplitPane;
	if (left.kind == AppCommandKind.SplitPane) {
		assert left.axis == Axis.SideBySide && left.before;
	}
	if (up.kind == AppCommandKind.SplitPane) {
		assert up.axis == Axis.Stacked && up.before;
	}
	const suffixes = ["left", "right", "up", "down"];
	const directions = [
		Direction.Left, Direction.Right, Direction.Up, Direction.Down,
	];
	for (let i: int32 = 0; i < suffixes.length; i++) {
		const focus = parsed([`focus_pane_${suffixes[i]}`]);
		const resize = parsed([`resize_pane_${suffixes[i]}`]);
		assert focus.kind == AppCommandKind.FocusDirection;
		assert resize.kind == AppCommandKind.ResizePane;
		if (focus.kind == AppCommandKind.FocusDirection) {
			assert focus.direction == directions[i];
		}
		if (resize.kind == AppCommandKind.ResizePane) {
			assert resize.direction == directions[i];
		}
	}
}

test "parseDo preserves pane and tab cycle and move amounts" {
	const names = [
		"focus_pane_previous", "focus_pane_next", "previous_tab", "next_tab",
		"move_tab_left", "move_tab_right",
	];
	const amounts = [-1, 1, -1, 1, -1, 1];
	for (let i: int32 = 0; i < names.length; i++) {
		const command = parsed([names[i]]);
		match (command.kind) {
			AppCommandKind.CyclePane => { assert command.by == amounts[i]; },
			AppCommandKind.CycleTab => { assert command.by == amounts[i]; },
			AppCommandKind.MoveTab => { assert command.by == amounts[i]; },
			_ => { assert false; },
		}
	}
}

test "parseDo keeps goto tab indices zero based" {
	for (let i: int32 = 1; i <= 9; i++) {
		const command = parsed([`goto_tab_${i}`]);
		assert command.kind == AppCommandKind.GotoTab;
		if (command.kind == AppCommandKind.GotoTab) {
			assert command.index == i - 1;
		}
	}
}

test "parseDo leaves omitted new tab and close pane targets null" {
	const create = parsed(["new_tab"]);
	const close = parsed(["close_pane"]);
	assert create.kind == AppCommandKind.NewTab;
	assert close.kind == AppCommandKind.ClosePane;
	if (create.kind == AppCommandKind.NewTab) { assert create.host === null; }
	if (close.kind == AppCommandKind.ClosePane) { assert close.pane === null; }
}

test "parseDo new_tab preserves local and remote host IDs" {
	for (const token of ["0", "7", "2147483647", "0007"]) {
		const command = parsed(["new_tab", token]);
		assert command.kind == AppCommandKind.NewTab;
		if (command.kind == AppCommandKind.NewTab) {
			const host = command.host;
			assert host !== null;
			if (host !== null) {
				const expected: int32 = token == "0" ? 0 :
					(token == "2147483647" ? 2147483647 : 7);
				assert host == (expected as HostId);
			}
		}
	}
}

test "parseDo close_pane preserves host scope and pane ID" {
	const command = parsed(["close_pane", "7", "11"]);
	assert command.kind == AppCommandKind.ClosePane;
	if (command.kind == AppCommandKind.ClosePane) {
		const pane = command.pane;
		assert pane !== null;
		if (pane !== null) {
			assert pane.host == (7 as HostId);
			assert pane.pane == (11 as PaneId);
		}
	}
}

test "parseDo focus_pane keeps identical pane IDs on different hosts distinct" {
	for (const host of [0, 7]) {
		const command = parsed(["focus_pane", String(host), "1"]);
		assert command.kind == AppCommandKind.FocusPane;
		if (command.kind == AppCommandKind.FocusPane) {
			assert command.pane.host == (host as HostId);
			assert command.pane.pane == (1 as PaneId);
		}
	}
}

test "parseDo select_tab retains a hosted tab ID rather than a goto index" {
	const command = parsed(["select_tab", "7", "13"]);
	assert command.kind == AppCommandKind.SelectTab;
	if (command.kind == AppCommandKind.SelectTab) {
		assert command.tab.host == (7 as HostId);
		assert command.tab.tab == (13 as TabId);
	}
}

test "parseDo preserves the largest pane and tab IDs and leading zeroes" {
	for (const token of ["1", "0001", "2147483647"]) {
		const expected: int32 = token == "2147483647" ? 2147483647 : 1;
		const focus = parsed(["focus_pane", "0", token]);
		assert focus.kind == AppCommandKind.FocusPane;
		if (focus.kind == AppCommandKind.FocusPane) {
			assert focus.pane.pane == (expected as PaneId);
		}
		const select = parsed(["select_tab", "0", token]);
		assert select.kind == AppCommandKind.SelectTab;
		if (select.kind == AppCommandKind.SelectTab) {
			assert select.tab.tab == (expected as TabId);
		}
	}
}

test "parseDo move_divider keeps both axes and signed int32 amounts" {
	const tokens = [
		"-2147483648", "2147483647", "+2147483647", "-19", "+19", "0", "-0",
		"0002", "-0002", "00000000000000000000000000000000000000000000002",
	];
	const amounts: int32[] = [
		-2147483648, 2147483647, 2147483647, -19, 19, 0, 0, 2, -2, 2,
	];
	for (const axis of ["side_by_side", "stacked"]) {
		for (let i: int32 = 0; i < tokens.length; i++) {
			const command = parsed(["move_divider", "7", "11", axis, tokens[i]]);
			assert command.kind == AppCommandKind.MoveDivider;
			if (command.kind == AppCommandKind.MoveDivider) {
				assert command.host == (7 as HostId);
				assert command.pane == (11 as PaneId);
				assert command.axis ==
					(axis == "stacked" ? Axis.Stacked : Axis.SideBySide);
				assert command.by == amounts[i];
			}
		}
	}
}

test "parseDo refuses empty unknown and non window names" {
	const cases: string[][] = [
		[], [""], ["unknown"], ["NewTab"], ["new-tab"], [" new_tab"],
		["send_text"],
		["confirm_close"], ["submit_host", "label", "address"],
	];
	for (const args of cases) {
		const result = parseDo(args);
		assert !result.ok;
		if (!result.ok) { assert result.error.length > 0; }
	}
}

test "parseDo refuses missing and extra parameter tokens" {
	const complete: string[][] = [
		["new_tab", "7"],
		["close_pane", "7", "11"],
		["focus_pane", "7", "11"],
		["select_tab", "7", "13"],
		["move_divider", "7", "11", "stacked", "-2"],
	];
	for (const args of complete) {
		for (let length: int32 = 1; length < args.length; length++) {
			if (length == 1 && (args[0] == "new_tab" || args[0] == "close_pane")) {
				continue;
			}
			assert !parseDo(args.slice(0, length)).ok;
		}
		assert !parseDo([...args, "extra"]).ok;
	}
}

test "parseDo rejects malformed and overflowing decimals in all numeric slots" {
	const bad = [
		"", " ", " 1", "1 ", "1\n", "1.0", "1.5", ".5", "1e2", "1E2",
		"1x", "0x10", "0b10", "1_000", "NaN", "Infinity", "+", "-", "--1",
		"+-1", "1-2", "2147483648", "+2147483648", "-2147483649", "4294967296",
		"99999999999999999999999999999999999999", "١", "１", "1\x00",
	];
	for (const token of bad) {
		assert !parseDo(["new_tab", token]).ok, token;
		assert !parseDo(["close_pane", token, "1"]).ok, token;
		assert !parseDo(["close_pane", "0", token]).ok, token;
		assert !parseDo(["focus_pane", token, "1"]).ok, token;
		assert !parseDo(["focus_pane", "0", token]).ok, token;
		assert !parseDo(["select_tab", token, "1"]).ok, token;
		assert !parseDo(["select_tab", "0", token]).ok, token;
		assert !parseDo(["move_divider", token, "1", "stacked", "0"]).ok;
		assert !parseDo(["move_divider", "0", token, "stacked", "0"]).ok;
		assert !parseDo(["move_divider", "0", "1", "stacked", token]).ok;
	}
}

test "parseDo requires digits only for IDs and positive pane and tab IDs" {
	for (const token of ["+1", "-0", "-1", "-2147483648"]) {
		assert !parseDo(["new_tab", token]).ok;
		assert !parseDo(["focus_pane", "0", token]).ok;
		assert !parseDo(["select_tab", "0", token]).ok;
	}
	for (const token of ["0", "0000"]) {
		assert !parseDo(["close_pane", "0", token]).ok;
		assert !parseDo(["focus_pane", "0", token]).ok;
		assert !parseDo(["select_tab", "0", token]).ok;
		assert !parseDo(["move_divider", "0", token, "stacked", "0"]).ok;
	}
}

test "parseDo refuses axes other than their exact catalog spellings" {
	const axes = [
		"", "horizontal", "vertical", "SideBySide", "STACKED", "stacked ",
	];
	for (const axis of axes) {
		assert !parseDo(["move_divider", "0", "1", axis, "0"]).ok;
	}
}

test "Session commands preserve machine ids and names" {
	const automatic = parsed(["new_session"]);
	assert automatic.kind == AppCommandKind.NewSession;
	if (automatic.kind == AppCommandKind.NewSession) {
		assert automatic.host === null && automatic.name === null;
	}
	const created = parsed(["new_session", "3"]);
	assert created.kind == AppCommandKind.NewSession;
	if (created.kind == AppCommandKind.NewSession) {
		const host = created.host;
		assert host !== null;
		if (host !== null) { assert host == (3 as HostId); }
	}
	const selected = parsed(["select_session", "0", "7"]);
	assert selected.kind == AppCommandKind.SelectSession;
	if (selected.kind == AppCommandKind.SelectSession) {
		assert selected.session.host == (0 as HostId);
		assert selected.session.session == (7 as SessionId);
	}
	const renamed = parsed(["rename_session", "3", "2", "Build café"]);
	assert renamed.kind == AppCommandKind.RenameSession;
	if (renamed.kind == AppCommandKind.RenameSession) {
		assert renamed.session.host == (3 as HostId);
		assert renamed.session.session == (2 as SessionId);
		assert renamed.name == "Build café";
	}
}

test "Session command domains and names are strict" {
	for (const args of [
		["new_session", "-1"],
		["select_session", "0", "0"],
		["select_session", "0", "2147483648"],
		["select_session", "0", "3.0"],
		["rename_session", "0", "1"],
		["rename_session", "0", "1", " "],
		["rename_session", "0", "1", "ok", "extra"],
	]) {
		assert !parseDo(args).ok;
	}
}

test "commandHelp lists only parseable forms and describes numeric domains" {
	const help = commandHelp();
	assert help.includes("  new_tab [HOST]\n");
	assert help.includes("  close_pane [HOST PANE]\n");
	assert help.includes("  focus_pane HOST PANE\n");
	assert help.includes("  select_tab HOST TAB\n");
	assert help.includes("  move_divider HOST PANE side_by_side|stacked BY\n");
	assert help.includes("HOST: decimal digits, 0..2147483647.");
	assert help.includes("PANE, TARGET, TAB and SESSION: decimal digits, 1..2147483647.");
	assert help.includes("  swap_panes HOST PANE TARGET\n");
	assert help.includes("  send_text HOST PANE TEXT\n");
	assert help.includes("  new_session [HOST]\n");
	assert help.includes("  select_session HOST SESSION\n");
	assert help.includes("  rename_session HOST SESSION NAME\n");
	assert help.includes("-2147483648..2147483647");
	assert help.includes("Leading zeroes are accepted.");
	assert help.includes("targets remain unspecified.");
	for (const name of actionNames().split(", ")) {
		const action = actionNamed(name);
		if (action !== null && commandOf(action) === null && paneCommandOf(action) === null) {
			assert !help.includes(`  ${name}\n`), name;
		}
	}
	for (const line of help.split("\n")) {
		if (!line.startsWith("  ")) { continue; }
		const words = line.slice(2).split(" ");
		const args: string[] = [words[0]];
		for (let i: int32 = 1; i < words.length; i++) {
			const word = words[i].replace("[", "").replace("]", "");
			const token = match (word) {
				"HOST" => "7",
				"PANE" => "11",
				"TARGET" => "12",
				"TEXT" => "echo hi",
				"TAB" => "13",
				"SESSION" => "17",
				"NAME" => "build session",
				"side_by_side|stacked" => "stacked",
				"BY" => "-2",
				"ROW" => "3",
				"COL" => "4",
				"cell|word|line" => "word",
				"left|right|up|down|page_up|page_down|home|end|line_start|line_end" => "page_up",
				_ => "",
			};
			assert token.length > 0, line;
			args.push(token);
		}
		assert parseDo(args).ok, line;
		if (line.includes("[")) { assert parseDo([words[0]]).ok; }
	}
}

test "a pane action runs on the focused pane and is listed with the window commands" {
	const scroll = parsed(["scroll_page_up"]);
	assert scroll.kind == AppCommandKind.PaneAction && scroll.pane === null && scroll.action.toString() == "PageUp";
	assert parsed(["copy"]).kind == AppCommandKind.PaneAction;
	assert commandHelp().includes("  select_all\n") && commandHelp().includes("  scroll_to_bottom\n");
}

test "swap_panes and send_text parse their pane arguments and refuse a self swap, an empty text and a wrong arity" {
	const swap = parsed(["swap_panes", "1", "2", "3"]);
	assert swap.kind == AppCommandKind.SwapPanes && (swap.pane.host as int32) == 1 &&
		(swap.pane.pane as int32) == 2 && (swap.target as int32) == 3;
	const send = parsed(["send_text", "1", "2", "echo hi\n"]);
	assert send.kind == AppCommandKind.SendText && (send.pane.pane as int32) == 2 && send.text == "echo hi\n";
	assert !parseDo(["swap_panes", "1", "2", "2"]).ok;
	assert !parseDo(["swap_panes", "1", "2"]).ok;
	assert !parseDo(["swap_panes", "1", "2", "0"]).ok;
	assert !parseDo(["send_text", "1", "2", ""]).ok;
	assert !parseDo(["send_text", "1", "2"]).ok;
	assert !parseDo(["send_text", "1", "0", "x"]).ok;
}

test "select and select_at_cursor parse a pane, a cell and a unit, and refuse an unknown unit by name" {
	const at = parsed(["select", "1", "2", "3", "4", "word"]);
	assert at.kind == AppCommandKind.SelectAt && (at.pane.host as int32) == 1 && (at.pane.pane as int32) == 2 &&
		at.row == 3 && at.col == 4 && at.unit == Unit.Word;
	const origin = parsed(["select", "0", "1", "0", "0", "cell"]);
	assert origin.kind == AppCommandKind.SelectAt && origin.row == 0 && origin.col == 0 && origin.unit == Unit.Cell;
	const line = parsed(["select", "0", "1", "2147483647", "5", "line"]);
	assert line.kind == AppCommandKind.SelectAt && line.row == 2147483647 && line.unit == Unit.Line;
	const cursor = parsed(["select_at_cursor", "1", "2", "line"]);
	assert cursor.kind == AppCommandKind.SelectAtCursor && (cursor.pane.pane as int32) == 2 && cursor.unit == Unit.Line;
	const unknown = parseDo(["select", "1", "2", "3", "4", "paragraph"]);
	assert !unknown.ok && unknown.error.includes("paragraph") && unknown.error.includes("cell|word|line");
	assert !parseDo(["select_at_cursor", "1", "2", "Word"]).ok;
	assert !parseDo(["select", "1", "0", "3", "4", "cell"]).ok;
	assert !parseDo(["select", "1", "2", "-1", "4", "cell"]).ok;
	assert !parseDo(["select", "1", "2", "3", "2147483648", "cell"]).ok;
	assert !parseDo(["select", "1", "2", "3", "cell"]).ok;
	assert !parseDo(["select_at_cursor", "1", "2"]).ok;
}

test "adjust_selection parses each direction and refuses an unknown one by name, and clear_selection takes a pane" {
	const steps: Step[] = [
		Step.Left, Step.Right, Step.Up, Step.Down, Step.PageUp,
		Step.PageDown, Step.Home, Step.End, Step.LineStart, Step.LineEnd,
	];
	const words: string[] = [
		"left", "right", "up", "down", "page_up",
		"page_down", "home", "end", "line_start", "line_end",
	];
	for (let i: int32 = 0; i < words.length; i++) {
		const c = parsed(["adjust_selection", "1", "2", words[i]]);
		assert c.kind == AppCommandKind.AdjustSelection && (c.pane.pane as int32) == 2 && c.step == steps[i], words[i];
	}
	const unknown = parseDo(["adjust_selection", "1", "2", "diagonal"]);
	assert !unknown.ok && unknown.error.includes("diagonal") && unknown.error.includes("page_up");
	assert !parseDo(["adjust_selection", "1", "2"]).ok;
	assert !parseDo(["adjust_selection", "1", "0", "left"]).ok;
	const clear = parsed(["clear_selection", "1", "2"]);
	assert clear.kind == AppCommandKind.ClearSelection && (clear.pane.host as int32) == 1 && (clear.pane.pane as int32) == 2;
	assert !parseDo(["clear_selection", "1"]).ok;
	assert !parseDo(["clear_selection", "1", "2", "3"]).ok;
}

test "the help lists the selection commands and their parameter words" {
	const help = commandHelp();
	assert help.includes("  select HOST PANE ROW COL cell|word|line\n");
	assert help.includes("  select_at_cursor HOST PANE cell|word|line\n");
	assert help.includes("  adjust_selection HOST PANE left|right|up|down|page_up|page_down|home|end|line_start|line_end\n");
	assert help.includes("  clear_selection HOST PANE\n");
	assert help.includes("ROW and COL: decimal digits, 0..2147483647");
	assert help.includes("unit: cell, word, line");
	assert help.includes("direction: left, right, up, down, page_up, page_down, home, end, line_start, line_end");
}

test "a view command parses as one word, refuses arguments and an unknown view, and the help names the views" {
	const c = parsed(["sidebar.refresh"]);
	if (c.kind == AppCommandKind.ViewCommand) {
		assert c.view == "sidebar" && c.command == "refresh", `${c.view}|${c.command}`;
	} else { assert false, c.kind.toString(); }
	const extra = parseDo(["sidebar.refresh", "now"]);
	assert !extra.ok && extra.error.includes("takes no arguments"), extra.ok ? "parsed" : extra.error;
	const unknown = parseDo(["footer.refresh"]);
	assert !unknown.ok && unknown.error.includes("footer is not a view"), unknown.ok ? "parsed" : unknown.error;
	assert commandHelp().includes("VIEW.COMMAND: delivers COMMAND to nextCommand() of that views.ms view (brand, topBar, sidebar, statusBar)");
}
