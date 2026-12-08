import { Axis, PaneId, SessionId, TabId } from "../workspace/tree";
import { HostId } from "../workspace/hosted";
import { AppCommand, AppCommandKind } from "./command";
import { Action } from "../input/bindings";
import { Step, Unit } from "../select/select";
import {
	MAX_WINDOW_PACKET_BYTES, WindowPacket, WindowReply, WindowReplyKind,
	WindowRequest, WindowRequestKind, readWindowReply, readWindowRequest,
} from "./windowWire";

function decoded(text: string): WindowRequest {
	const got = readWindowRequest(text);
	if (!got.ok) { throw new Error(got.error); }
	return got.value;
}

test "the window wire preserves real nullable distinct and nested commands" {
	const commands: AppCommand[] = [
		{ kind: AppCommandKind.NewTab, host: null },
		{ kind: AppCommandKind.NewTab, host: 3 as HostId },
		{ kind: AppCommandKind.CloseTab },
		{ kind: AppCommandKind.CloseTabAt,
			tab: { host: 3 as HostId, tab: 11 as TabId } },
		{ kind: AppCommandKind.NewSession, host: null, name: null },
		{ kind: AppCommandKind.NewSession, host: 3 as HostId, name: "Build café" },
		{ kind: AppCommandKind.SelectSession,
			session: { host: 3 as HostId, session: 2 as SessionId } },
		{ kind: AppCommandKind.RenameSession,
			session: { host: 3 as HostId, session: 2 as SessionId }, name: "Build" },
		{ kind: AppCommandKind.ChooseHost, host: 7 as HostId },
		{ kind: AppCommandKind.ClosePane, pane: null },
		{ kind: AppCommandKind.SplitPane, pane: null, axis: Axis.Stacked, before: true },
		{
			kind: AppCommandKind.SplitPane,
			pane: { host: 3 as HostId, pane: 2 as PaneId }, axis: Axis.SideBySide, before: false,
		},
		{ kind: AppCommandKind.ZoomPane, pane: { host: 3 as HostId, pane: 2 as PaneId } },
		{
			kind: AppCommandKind.ClosePane,
			pane: { host: 3 as HostId, pane: 2 as PaneId },
		},
		{
			kind: AppCommandKind.FocusPane,
			pane: { host: 3 as HostId, pane: 2 as PaneId },
		},
		{
			kind: AppCommandKind.SelectTab,
			tab: { host: 3 as HostId, tab: 2 as TabId },
		},
		{
			kind: AppCommandKind.MoveDivider,
			host: 3 as HostId, pane: 2 as PaneId,
			axis: Axis.SideBySide, by: -2147483648,
		},
		{ kind: AppCommandKind.OpenConfig },
		{ kind: AppCommandKind.ReloadConfig },
		{ kind: AppCommandKind.CloseWindow },
		{ kind: AppCommandKind.SubmitHost, label: "café", address: "a\nb" },
		{ kind: AppCommandKind.PaneAction, pane: null, action: Action.PageUp },
		{ kind: AppCommandKind.PaneAction, pane: { host: 3 as HostId, pane: 2 as PaneId }, action: Action.Copy },
		{ kind: AppCommandKind.SwapPanes, pane: { host: 3 as HostId, pane: 2 as PaneId }, target: 4 as PaneId },
		{ kind: AppCommandKind.SendText, pane: { host: 0 as HostId, pane: 1 as PaneId }, text: "ls\n\"é\"" },
	];
	for (const command of commands) {
		const request: WindowRequest = { kind: WindowRequestKind.Run, command };
		const text = JSON.stringify(request);
		assert JSON.stringify(decoded(text)) == text;
	}
	assert decoded('{"kind":"Status"}').kind == WindowRequestKind.Status;
}

test "window requests refuse invalid shapes and identifier domains" {
	for (const text of [
		"not json", "null", "[]", "{}", '{"kind":"Missing"}',
		'{"kind":"Run"}',
		'{"kind":"Run","command":{"kind":"Missing"}}',
		'{"kind":"Run","command":{"kind":"ChooseHost","host":"x"}}',
		'{"kind":"Run","command":{"kind":"ChooseHost","host":-1}}',
		'{"kind":"Run","command":{"kind":"FocusPane","pane":{"host":0,"pane":0}}}',
		'{"kind":"Run","command":{"kind":"SelectTab","tab":{"host":0,"tab":0}}}',
		'{"kind":"Run","command":{"kind":"GotoTab","index":-1}}',
	]) {
		assert !readWindowRequest(text).ok, text;
	}
	for (const pane of [0, 1]) {
		const split: WindowRequest = { kind: WindowRequestKind.Run, command: {
			kind: AppCommandKind.SplitPane, pane: { host: 0 as HostId, pane: pane as PaneId },
			axis: Axis.SideBySide, before: false,
		} };
		const zoom: WindowRequest = { kind: WindowRequestKind.Run, command: {
			kind: AppCommandKind.ZoomPane, pane: { host: 0 as HostId, pane: pane as PaneId },
		} };
		assert readWindowRequest(JSON.stringify(split)).ok == (pane == 1);
		assert readWindowRequest(JSON.stringify(zoom)).ok == (pane == 1);
	}
}

test "Session request ids and names are validated, and a null host or name asks for the default" {
	assert readWindowRequest('{"kind":"Run","command":{"kind":"NewSession","host":null}}').ok;
	for (const command of [
		'{"kind":"NewSession","host":-1,"name":null}',
		'{"kind":"NewSession","host":null,"name":" "}',
		'{"kind":"SelectSession","session":{"host":0,"session":0}}',
		'{"kind":"SelectSession","session":{"host":-1,"session":1}}',
		'{"kind":"RenameSession","session":{"host":0,"session":1},"name":""}',
		'{"kind":"RenameSession","session":{"host":0,"session":2147483648},"name":"x"}',
	]) {
		assert !readWindowRequest('{"kind":"Run","command":' + command + '}').ok, command;
	}
}

test "wire integers never narrow silently or accept floating encodings" {
	for (const token of [
		"2147483648", "-2147483649", "4294967297", "18446744073709551617",
		"3.5", "3.0", "3e0", "01", "-",
	]) {
		const text = '{"kind":"Run","command":' +
			`{"kind":"ChooseHost","host":${token}}}`;
		assert !readWindowRequest(text).ok, token;
	}
}

test "request bounds are checked before recursive typed decoding" {
	assert !readWindowRequest("[".repeat(65) + "0" + "]".repeat(65)).ok;
	assert !readWindowRequest(" ".repeat(MAX_WINDOW_PACKET_BYTES + 1)).ok;
	const quoted = JSON.stringify({
		kind: "Run", command: {
			kind: "SubmitHost", label: "[".repeat(100), address: "-1e20",
		},
	});
	assert readWindowRequest(quoted).ok;
}

test "newline packets preserve fragmented UTF8 and escaped JSON newlines" {
	const packet = new WindowPacket();
	const text = '{"kind":"Run","command":' +
		'{"kind":"SubmitHost","label":"café","address":"a\\nb"}}';
	const bytes = (text + "\n").asBytes();
	for (let i: int32 = 0; i < bytes.length - 1; i++) {
		const got = packet.push(bytes.slice(i, i + 1));
		assert got.ok && got.value === null;
	}
	const got = packet.push(bytes.slice(bytes.length - 1));
	assert got.ok && got.value == text;
	assert !packet.push("\n".asBytes()).ok;
}

test "packets reject multiple requests and bounded accumulation overflow" {
	assert !new WindowPacket().push("{}\n{}\n".asBytes()).ok;
	const packet = new WindowPacket();
	assert packet.push("x".repeat(MAX_WINDOW_PACKET_BYTES).asBytes()).ok;
	assert !packet.push("\n".asBytes()).ok;
}

test "packets refuse lossy text decoding" {
	const invalid: uint8[] = [0x22, 0x80, 0x22, 10];
	const got = new WindowPacket().push(invalid);
	assert !got.ok && got.error.includes("encoding");
}

test "window replies enforce identity shape and nesting limits" {
	const valid = readWindowReply('{"kind":"Accepted","pid":2147483647}');
	assert valid.ok;
	for (const text of [
		'null', '{}', '{"kind":"Other"}',
		'{"kind":"Accepted"}', '{"kind":"Accepted","pid":"7"}',
		'{"kind":"Accepted","pid":0}', '{"kind":"Accepted","pid":-1}',
		'{"kind":"Accepted","pid":4294967297}',
		'{"kind":"Failed","message":""}',
		"[".repeat(65) + "0" + "]".repeat(65),
	]) {
		const got = readWindowReply(text);
		assert !got.ok, text;
	}
}

test "acceptance and error replies use the ordinary tagged JSON codec" {
	const replies: WindowReply[] = [
		{ kind: WindowReplyKind.Accepted, pid: 7 },
		{ kind: WindowReplyKind.Failed, message: "no such window" },
	];
	for (const reply of replies) {
		const text = JSON.stringify(reply);
		const got = JSON.parse<WindowReply>(text);
		assert got.ok, got.ok ? "" : got.error;
		assert JSON.stringify(got.value) == text;
	}
}

test "a pane action request names a pane action and a real pane" {
	const run = (pane: int32, action: Action): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.PaneAction, pane: { host: 0 as HostId, pane: pane as PaneId }, action: action },
	} as WindowRequest)).ok;
	assert run(1, Action.SelectAll);
	assert !run(0, Action.SelectAll);
	assert !run(1, Action.CloseWindow);
	assert !run(1, Action.SplitRight);
}

test "swap and send_text requests name real panes, two different panes and a nonempty text" {
	const swap = (pane: int32, target: int32): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.SwapPanes, pane: { host: 0 as HostId, pane: pane as PaneId }, target: target as PaneId },
	} as WindowRequest)).ok;
	assert swap(1, 2);
	assert !swap(0, 2);
	assert !swap(1, 0);
	assert !swap(2, 2);
	const send = (pane: int32, text: string): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.SendText, pane: { host: 0 as HostId, pane: pane as PaneId }, text: text },
	} as WindowRequest)).ok;
	assert send(1, "x");
	assert !send(0, "x");
	assert !send(1, "");
}

test "a view command request names a view and a nonempty command" {
	const toView = (view: string, command: string): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.ViewCommand, view: view, command: command },
	} as WindowRequest)).ok;
	assert toView("sidebar", "refresh");
	assert toView("footer", "refresh");
	assert !toView("", "refresh");
	assert !toView("sidebar", "");
}

test "selection requests name a real pane and a cell inside the numbers, and the words the wire knows" {
	const at = (pane: int32, row: int32, col: int32): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.SelectAt, pane: { host: 0 as HostId, pane: pane as PaneId }, row: row, col: col, unit: Unit.Word },
	} as WindowRequest)).ok;
	assert at(1, 0, 0);
	assert at(1, 2147483647, 5);
	assert !at(0, 0, 0);
	assert !at(1, -1, 0);
	assert !at(1, 0, -1);
	const cursor = (pane: int32): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.SelectAtCursor, pane: { host: 0 as HostId, pane: pane as PaneId }, unit: Unit.Line },
	} as WindowRequest)).ok;
	assert cursor(1);
	assert !cursor(0);
	const adjust = (pane: int32): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.AdjustSelection, pane: { host: 0 as HostId, pane: pane as PaneId }, step: Step.PageUp },
	} as WindowRequest)).ok;
	assert adjust(1);
	assert !adjust(0);
	const clear = (host: int32, pane: int32): boolean => readWindowRequest(JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.ClearSelection, pane: { host: host as HostId, pane: pane as PaneId } },
	} as WindowRequest)).ok;
	assert clear(0, 1);
	assert !clear(-1, 1);
	assert !clear(0, 0);
}

test "a request with a unit or direction word the wire does not know is refused" {
	const unit = JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.SelectAtCursor, pane: { host: 0 as HostId, pane: 1 as PaneId }, unit: Unit.Line },
	} as WindowRequest);
	assert unit.includes("Line");
	assert readWindowRequest(unit).ok;
	assert !readWindowRequest(unit.replace("Line", "Paragraph")).ok;
	const step = JSON.stringify({
		kind: WindowRequestKind.Run,
		command: { kind: AppCommandKind.AdjustSelection, pane: { host: 0 as HostId, pane: 1 as PaneId }, step: Step.LineEnd },
	} as WindowRequest);
	assert step.includes("LineEnd");
	assert readWindowRequest(step).ok;
	assert !readWindowRequest(step.replace("LineEnd", "Diagonal")).ok;
}
