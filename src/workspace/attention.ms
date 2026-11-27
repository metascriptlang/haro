import { ProgramNeed, ProgramReport, ProgramState } from "../vt/programStatus";
import { PaneContext, empty } from "./paneContext";
import { PaneId } from "./tree";

export enum Alert {
	None,
	NeedsYou,
	Finished,
}

function stuck(state: ProgramState | null): boolean {
	return state == ProgramState.Blocked || state == ProgramState.Error;
}

function busy(state: ProgramState | null): boolean {
	return state == ProgramState.Working || stuck(state);
}

export function shownState(
	state: ProgramState,
	turns: uint64,
	seen: uint64,
): ProgramState {
	return match (state) {
		ProgramState.Idle | ProgramState.Done =>
			turns > seen ? ProgramState.Done : ProgramState.Idle,
		_ => state,
	};
}

export function alertOf(
	was: ProgramState | null,
	now: ProgramState | null,
	looking: boolean,
): Alert {
	if (stuck(now) && !stuck(was)) { return Alert.NeedsYou; }
	if (busy(was) && now !== null && !busy(now) && !looking) {
		return Alert.Finished;
	}
	return Alert.None;
}

function invisibleFormat(code: int32): boolean {
	return code == 0x061c || code == 0x00ad || code == 0xfeff ||
		(code >= 0x200b && code <= 0x200f) ||
		(code >= 0x202a && code <= 0x202e) ||
		(code >= 0x2060 && code <= 0x2069);
}

export function visibleText(text: string): string {
	let out = "";
	let from: int32 = 0;
	for (let i: int32 = 0; i < text.length; i++) {
		if (invisibleFormat(text.charCodeAt(i) as int32)) {
			out += text.slice(from, i);
			from = i + 1;
		}
	}
	return out + text.slice(from, text.length);
}

export struct AgentAlert {
	pane: PaneId;
	alert: Alert;
	app: string;
	message: string;
}

export function rootOf(context: PaneContext): ProgramReport | null {
	return context.programs.find((r: ProgramReport): boolean => r.id == "");
}

export function alertsOf(
	before: PaneContext[],
	after: PaneContext[],
	lookingAt: PaneId | null,
): AgentAlert[] {
	const alerts: AgentAlert[] = [];
	for (const next of after) {
		const known = before.find((c: PaneContext): boolean =>
			c.pane == next.pane);
		if (known === null) { continue; }
		const was = rootOf(known);
		const now = rootOf(next);
		const alert = alertOf(was?.state ?? null, now?.state ?? null,
			lookingAt !== null && lookingAt == next.pane);
		if (alert == Alert.None || now === null) { continue; }
		alerts.push({
			pane: next.pane, alert: alert, app: now.app, message: now.message,
		});
	}
	return alerts;
}

test "a finished turn shows done until someone looks, whatever the program says" {
	assert shownState(ProgramState.Idle, 1, 0) == ProgramState.Done;
	assert shownState(ProgramState.Done, 1, 0) == ProgramState.Done;
	assert shownState(ProgramState.Done, 1, 1) == ProgramState.Idle;
	assert shownState(ProgramState.Idle, 0, 0) == ProgramState.Idle;
}

test "working, blocked and error show as reported, seen or not" {
	assert shownState(ProgramState.Working, 1, 0) == ProgramState.Working;
	assert shownState(ProgramState.Blocked, 1, 1) == ProgramState.Blocked;
	assert shownState(ProgramState.Error, 0, 0) == ProgramState.Error;
}

test "needing the person alerts once, looking or not" {
	const working = ProgramState.Working;
	assert alertOf(working, ProgramState.Blocked, true) == Alert.NeedsYou;
	assert alertOf(working, ProgramState.Error, false) == Alert.NeedsYou;
	assert alertOf(null, ProgramState.Blocked, false) == Alert.NeedsYou;
	assert alertOf(ProgramState.Blocked, ProgramState.Error, false) ==
		Alert.None;
}

test "finishing alerts only when nobody looks and the program stays" {
	const working = ProgramState.Working;
	assert alertOf(working, ProgramState.Done, false) == Alert.Finished;
	assert alertOf(ProgramState.Blocked, ProgramState.Idle, false) ==
		Alert.Finished;
	assert alertOf(working, ProgramState.Done, true) == Alert.None;
	assert alertOf(working, null, false) == Alert.None;
	assert alertOf(ProgramState.Idle, ProgramState.Done, false) == Alert.None;
	assert alertOf(null, working, false) == Alert.None;
}

function withRoot(pane: int32, state: ProgramState | null): PaneContext {
	let context = PaneContext.empty(pane as PaneId);
	if (state !== null) {
		context.programs = [{
			id: "", state: state, need: ProgramNeed.None, progress: -1,
			app: "claude-code", title: "", message: "",
		}];
	}
	return context;
}

test "alerts come from known panes only, and finishing skips the pane in view" {
	const before = [withRoot(1, ProgramState.Working),
		withRoot(2, ProgramState.Working), withRoot(3, null)];
	const after = [withRoot(1, ProgramState.Done),
		withRoot(2, ProgramState.Done), withRoot(3, ProgramState.Blocked),
		withRoot(4, ProgramState.Blocked)];
	const alerts = alertsOf(before, after, 2 as PaneId);
	assert alerts.length == 2;
	assert alerts[0].pane == (1 as PaneId) && alerts[0].alert == Alert.Finished;
	assert alerts[1].pane == (3 as PaneId) && alerts[1].alert == Alert.NeedsYou;
	assert alerts[1].app == "claude-code";
	assert alertsOf([], after, null).length == 0;
}

test "text shown outside the grid loses direction overrides and invisible marks" {
	assert visibleText("ok") == "ok";
	assert visibleText("\u{202e}gnp.exe\u{202c} done") == "gnp.exe done";
	assert visibleText("a\u{200b}b\u{2066}c\u{feff}") == "abc";
	assert visibleText("Bản dựng xong 🚀") == "Bản dựng xong 🚀";
}
