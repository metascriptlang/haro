import { flush } from "../../../../neon/src/core/runtime";
import { parse } from "../../config/parse";
import { ProgramNeed, ProgramState } from "../../vt/programStatus";
import { PaneContext, empty } from "../../workspace/paneContext";
import { PaneId } from "../../workspace/tree";
import { desktopFor } from "./desktop";
import { LinkedHost } from "./linkedHost";
import { alertAgents } from "./paneMetadata";
import { WorkspaceView, primary } from "./view";
import { Notes, openView } from "./workspaceTestSupport";

const PANE = 1 as PaneId;

function agent(state: ProgramState): PaneContext {
	return { ...PaneContext.empty(PANE), programs: [{
		id: "", state, need: ProgramNeed.None, progress: -1,
		app: "claude-code", title: "", message: "",
	}] };
}

function turns(v: WorkspaceView, h: LinkedHost, to: ProgramState): void {
	const before = h.contexts;
	h.contexts = [agent(to)];
	v.alertAgents(h, before);
}

function configured(v: WorkspaceView, json: string): void {
	const c = parse(json);
	if (!c.ok) { throw new Error(c.error); }
	v.setConfig(c.value);
	flush();
}

test "an agent that needs the person sounds once, with a silent notification beside it" {
	const notes = new Notes();
	const v = openView(notes);
	const h = v.primary();
	turns(v, h, ProgramState.Working);
	assert notes.rung.length == 0;
	turns(v, h, ProgramState.Blocked);
	assert notes.rung.join(",") == "Haro's own", notes.rung.join(",");
	assert notes.notified.length == 1 && notes.notified[0].endsWith("|true"),
		notes.notified.join(",");
}

test "a turn the person stops with Escape ends without a sound" {
	const notes = new Notes();
	const v = openView(notes);
	const h = v.primary();
	turns(v, h, ProgramState.Working);
	desktopFor(v, { host: h.id, pane: PANE }).stoppingKey();
	turns(v, h, ProgramState.Idle);
	assert notes.rung.length == 0;
}

test "the config silences the sound or names the file that plays" {
	const notes = new Notes();
	const v = openView(notes);
	const h = v.primary();
	configured(v, `{"agentSound":false}`);
	turns(v, h, ProgramState.Working);
	turns(v, h, ProgramState.Done);
	assert notes.rung.length == 0;
	configured(v, `{"agentSoundFile":"~/bell.wav"}`);
	turns(v, h, ProgramState.Working);
	turns(v, h, ProgramState.Done);
	assert notes.rung.join(",") == "~/bell.wav", notes.rung.join(",");
}
