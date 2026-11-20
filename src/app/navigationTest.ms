import {
	CommandKind, Workspace, apply, create,
} from "../workspace/workspace";
import { PaneContext, empty } from "../workspace/paneContext";
import { ProgramNeed, ProgramState } from "../vt/programStatus";
import {
	agentLabel, firstContext, sessionDetail, sessionLabel, sidebarAgents, tabLabel,
} from "./navigation";

function workspace(): Workspace {
	const made = Workspace.create({ cols: 1, rows: 1 });
	if (!made.ok) { throw new Error("workspace creation failed"); }
	const w = made.value;
	const opened = w.apply({ kind: CommandKind.NewTab }, 80, 24);
	if (!opened.ok) { throw new Error("tab creation failed"); }
	return w;
}

test "Tab numbers follow Session order and explicit names survive reordering" {
	const w = workspace();
	assert w.apply({ kind: CommandKind.NewTab }, 80, 24).ok;
	assert w.apply({ kind: CommandKind.NewSession, name: "other" }, 80, 24).ok;
	assert tabLabel(w.tabs[0], w.tabs) == "1";
	assert tabLabel(w.tabs[1], w.tabs) == "2";
	assert tabLabel(w.tabs[2], w.tabs) == "1";
	const reordered = [w.tabs[1], w.tabs[0], w.tabs[2]];
	assert tabLabel(w.tabs[0], reordered) == "2";
	assert w.apply({ kind: CommandKind.RenameTab,
		tab: w.tabs[0].id, title: "Compile" }, 80, 24).ok;
	assert tabLabel(w.tabs[0], reordered) == "Compile";
	assert w.apply({ kind: CommandKind.RenameTab,
		tab: w.tabs[0].id, title: "" }, 80, 24).ok;
	assert tabLabel(w.tabs[0], w.tabs) == "1";
}

test "automatic Session names use the first checkout, not focus or terminal title" {
	const w = workspace();
	const s = w.sessions[0];
	let context = PaneContext.empty(w.tabs[0].focused);
	context.folder = "compiler-wt-fix";
	context.repo = "compiler";
	context.branch = "fix";
	context.cwd = "/src/compiler-wt-fix/subdirectory";
	assert sessionLabel(s, w.tabs, [context]) == "compiler-wt-fix";
	assert sessionDetail("compiler-wt-fix", context) == "fix";
	assert w.apply({ kind: CommandKind.NewTab }, 80, 24).ok;
	let other = PaneContext.empty(w.tabs[1].focused);
	other.folder = "other";
	assert sessionLabel(s, w.tabs, [context, other]) == "compiler-wt-fix";
	assert firstContext(s, w.tabs, [context, other])?.cwd == context.cwd;
	assert w.apply({ kind: CommandKind.RenameSession,
		session: s.id, name: "Session 1" }, 80, 24).ok;
	assert sessionLabel(s, w.tabs, [context, other]) == "Session 1";
}

test "Session detail is the checkout branch, main included, and empty outside Git" {
	const w = workspace();
	let context = PaneContext.empty(w.tabs[0].focused);
	context.repo = "compiler";
	context.branch = "main";
	assert sessionDetail("compiler", context) == "main";
	context.branch = "";
	assert sessionDetail("compiler", context) == "";
	assert sessionDetail("compiler", null) == "";
}

test "only reports produce Agent rows, and several agents retain distinct titles" {
	const w = workspace();
	assert sidebarAgents(w, [], true, (): string => "user@host:~").length == 0;
	let context = PaneContext.empty(w.tabs[0].focused);
	context.folder = "compiler";
	context.programs = [{
		id: "", state: ProgramState.Working, need: ProgramNeed.None,
		progress: -1, app: "pi", title: "build system", message: "",
	}];
	assert w.apply({ kind: CommandKind.RenameTab,
		tab: w.tabs[0].id, title: "named work" }, 80, 24).ok;
	const one = sidebarAgents(w, [context], true, (): string => "user@host:~");
	assert one.length == 1 && one[0].title == "named work";
	assert one[0].sessionName == "compiler" && one[0].focused;
	context.programs.push({
		id: "child", state: ProgramState.Blocked, need: ProgramNeed.Question,
		progress: -1, app: "", title: "review", message: "Which behaviour?",
	});
	const two = sidebarAgents(w, [context], false, (): string => "user@host:~");
	assert two.length == 2;
	assert two[0].title == "build system" && two[1].title == "review";
	assert two[1].app == "Pi";
	assert !two[0].focused && !two[1].focused;
	assert agentLabel(null, 1, { ...context.programs[0], title: "" },
		"user@host:~", "pi") == "Pi";
}

test "an agent's finished turn reads done until it is seen, its children as reported" {
	const w = workspace();
	let context = PaneContext.empty(w.tabs[0].focused);
	context.programs = [{
		id: "", state: ProgramState.Done, need: ProgramNeed.None,
		progress: -1, app: "claude-code", title: "", message: "",
	}, {
		id: "task", state: ProgramState.Done, need: ProgramNeed.None,
		progress: -1, app: "", title: "", message: "",
	}];
	context.turns = 1;
	const unseen = sidebarAgents(w, [context], true, (): string => "");
	assert unseen[0].state == ProgramState.Done;
	context.seen = 1;
	const seen = sidebarAgents(w, [context], true, (): string => "");
	assert seen[0].state == ProgramState.Idle;
	assert seen[1].state == ProgramState.Done;
	context.programs[0].state = ProgramState.Idle;
	context.turns = 2;
	const again = sidebarAgents(w, [context], true, (): string => "");
	assert again[0].state == ProgramState.Done;
}
