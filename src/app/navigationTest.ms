import {
	CommandKind, Workspace, apply, create,
} from "../workspace/workspace";
import { Axis, PaneId } from "../workspace/tree";
import { PaneContext, empty } from "../workspace/paneContext";
import { ProgramNeed, ProgramReport, ProgramState } from "../vt/programStatus";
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

test "Agents follow moved tabs and nested pane slots instead of report arrival" {
	const w = workspace();
	const first = w.tabs[0].focused;
	assert w.apply({ kind: CommandKind.Split, pane: first, axis: Axis.SideBySide, before: true }, 80, 24).ok;
	assert w.apply({ kind: CommandKind.Split, pane: first, axis: Axis.Stacked, before: true }, 80, 24).ok;
	assert w.apply({ kind: CommandKind.NewTab }, 80, 24).ok;
	const contexts = [3, 4, 1, 2].map((id: int32): PaneContext => {
		let c = PaneContext.empty(id as PaneId);
		c.programs = [{ id: "", state: ProgramState.Working, need: ProgramNeed.None,
			progress: -1, app: "pi", title: "task", message: "" }];
		return c;
	});
	const order = (): string => sidebarAgents(w, contexts, true, (): string => "").map((a): int32 => a.pane).join(",");
	assert order() == "2,3,1,4", order();
	const tabs = sidebarAgents(w, contexts, true, (): string => "").map((a): int32 => a.tab);
	assert tabs.join(",") == [w.tabs[0].id, w.tabs[0].id, w.tabs[0].id, w.tabs[1].id].map((t): int32 => t as int32).join(","), tabs.join(",");
	assert w.apply({ kind: CommandKind.MoveTab, by: -1 }, 80, 24).ok;
	contexts[0].programs[0].state = ProgramState.Blocked;
	assert order() == "4,2,3,1", order();
	contexts[0].programs = [];
	assert order() == "4,2,1", order();
}

test "only a program's own report makes an Agent row, its subtasks stay inside it" {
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
	assert one.length == 1 && one[0].title == "build system";
	assert one[0].sessionName == "compiler" && one[0].focused;
	context.programs.push({
		id: "subagents/a1", state: ProgramState.Blocked, need: ProgramNeed.Question,
		progress: -1, app: "pi-subagents", title: "review", message: "Waiting for a reply",
	});
	context.programs.push({
		id: "subagents/b2", state: ProgramState.Working, need: ProgramNeed.None,
		progress: -1, app: "pi-subagents", title: "scout", message: "Running",
	});
	const still = sidebarAgents(w, [context], false, (): string => "user@host:~");
	assert still.length == 1 && still[0].title == "build system";
	assert still[0].app == "Pi" && still[0].state == ProgramState.Working;
	assert !still[0].focused;
	context.programs = context.programs.slice(1, context.programs.length);
	assert sidebarAgents(w, [context], true, (): string => "").length == 0;
	assert agentLabel(null, 1, { ...context.programs[0], title: "" },
		"user@host:~", "pi", "") == "Pi";
}

test "an agent row reads the agent's session name, else a named tab, else its folder" {
	const report: ProgramReport = {
		id: "", state: ProgramState.Idle, need: ProgramNeed.None,
		progress: -1, app: "claude-code", title: "", message: "",
	};
	assert agentLabel(null, 1, report, "\u2733 haro-main", "claude-code", "haro") == "haro-main";
	assert agentLabel(null, 1, report, "\u2802 Fix the login", "claude-code", "haro") == "Fix the login";
	assert agentLabel(null, 1, report, "[ ! ] review the diff", "codex", "haro") == "review the diff";
	assert agentLabel(null, 1, report, "\u2733 Claude Code", "claude-code", "haro") == "haro";
	assert agentLabel(null, 1, report, "~/metascript/haro", "claude-code", "haro") == "haro";
	assert agentLabel(null, 1, report, "user@box:~", "claude-code", "haro") == "haro";
	assert agentLabel("named work", 1, report, "", "claude-code", "haro") == "named work";
	assert agentLabel("named work", 2, report, "", "claude-code", "haro") == "haro";
	assert agentLabel("named work", 1, report, "\u2733 haro-main", "claude-code", "haro") == "haro-main";
	assert agentLabel(null, 1, { ...report, title: "\u2726 build system" }, "\u2733 haro-main", "pi", "haro")
		== "build system";
	assert agentLabel(null, 1, report, "[web] login", "codex", "haro") == "[web] login";
	assert agentLabel(null, 1, report, "\u4fee\u6b63 login", "codex", "haro") == "\u4fee\u6b63 login";
	assert agentLabel(null, 1, report, "", "claude-code", "") == "Claude Code";
	assert agentLabel(null, 1, report, "\u03c0 - haro-sub - haro", "pi", "haro") == "haro-sub";
	assert agentLabel(null, 1, report, "\u280b \u03c0 - haro-sub - haro", "pi", "haro") == "haro-sub";
	assert agentLabel(null, 1, report, "\u03c0 - haro", "pi", "haro") == "haro";
	assert agentLabel("named work", 1, report, "\u03c0 - haro", "pi", "haro") == "named work";
	assert agentLabel(null, 1, report, "Fix login - part 2", "codex", "haro") == "Fix login - part 2";
}

test "an agent's finished turn reads done until it is seen" {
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
	assert seen.length == 1 && seen[0].state == ProgramState.Idle;
	context.programs[0].state = ProgramState.Idle;
	context.turns = 2;
	const again = sidebarAgents(w, [context], true, (): string => "");
	assert again[0].state == ProgramState.Done;
}
