import { ProgramState } from "../vt/programStatus";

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
