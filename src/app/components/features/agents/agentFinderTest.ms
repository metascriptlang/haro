import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { neonEvent } from "../../../../../../neon/src/render/event";
import {
	HostNode, MockNode, fireEventWith, mockHost, mockNode, mockToString, render,
} from "../../../../../../neon/src/render/host";
import {
	AgentFinderView, AppCommand, AppCommandKind, HostId, PaneId, ProgramNeed, ProgramState, SidebarAgent,
	SidebarHost,
} from "../../../../surface/surface";
import { eventNodes, mockSurface } from "../../../surfaceTestSupport";
import { AgentFinder } from "./agentFinder";

function agent(pane: int32, title: string, session: int32, state: ProgramState): SidebarAgent {
	return {
		id: "", pane: pane, session: session, sessionName: session == 1 ? "haro" : "neon",
		repo: "", title: title, app: "Codex", state: state, need: ProgramNeed.None,
		progress: -1, message: "", focused: false,
	};
}

function machine(id: int32, label: string, agents: SidebarAgent[]): SidebarHost {
	return {
		id: id, label: label, state: "", latency: "", reason: "", header: false,
		shown: id == 0, live: true, sessions: [], agents: agents, metadataError: "",
		tabs: [], home: "",
	};
}

function key(node: MockNode, code: string): void {
	const e = neonEvent("keydown");
	e.code = code;
	fireEventWith(node, "onKeyDown", e);
	flush();
}

function press(node: MockNode): void {
	fireEventWith(node, "onPress", neonEvent("press"));
	flush();
}

test "the finder lists agents by session and its keys and presses dispatch typed commands" {
	const [finder, setFinder] = createSignal<AgentFinderView | null>(null);
	const h = mockSurface();
	h.hosts = accessor((): SidebarHost[] => [
		machine(0, "local", [agent(1, "tests", 1, ProgramState.Idle), agent(2, "docs", 2, ProgramState.Working)]),
		machine(4, "build", [agent(1, "deploy", 1, ProgramState.Blocked)]),
	]);
	h.agentFinder = finder;
	const commands: AppCommand[] = [];
	h.run = (c: AppCommand): void => { commands.push(c); };
	const root = mockNode("root");
	const dispose = render(element(<AgentFinder haro={h} />), mockHost(), root as unknown as HostNode);
	try {
		assert !mockToString(root).includes("Go to agent");
		setFinder({ filter: "", picked: { host: 0 as HostId, pane: 2 as PaneId } });
		flush();
		const shown = mockToString(root);
		assert shown.includes("Go to agent") && shown.includes("haro · build");
		assert shown.indexOf("deploy") < shown.indexOf("docs") && shown.indexOf("docs") < shown.indexOf("tests"), shown;
		const card = eventNodes(root, "onKeyDown")[0];
		key(card, "ArrowDown");
		key(card, "ArrowUp");
		key(card, "Enter");
		key(card, "Escape");
		key(card, "KeyA");
		assert commands.length == 4, `${commands.length}`;
		const down = commands[0];
		assert down.kind == AppCommandKind.StepAgent && down.by == 1;
		const up = commands[1];
		assert up.kind == AppCommandKind.StepAgent && up.by == -1;
		const chosen = commands[2];
		assert chosen.kind == AppCommandKind.ChooseAgent;
		if (chosen.kind == AppCommandKind.ChooseAgent) {
			assert chosen.pane.host == (0 as HostId) && chosen.pane.pane == (2 as PaneId);
		}
		assert commands[3].kind == AppCommandKind.DismissAgentFinder;

		const field = eventNodes(root, "onChangeText")[0];
		const typed = neonEvent("change");
		typed.value = "doc";
		fireEventWith(field, "onChangeText", typed);
		flush();
		const filtered = commands[4];
		assert filtered.kind == AppCommandKind.FilterAgents && filtered.filter == "doc";

		const rows = eventNodes(root, "onPress").filter((n: MockNode): boolean =>
			mockToString(n).startsWith("<pressable") && mockToString(n).includes(">docs<"));
		assert rows.length == 1;
		press(rows[0]);
		const pressed = commands[5];
		assert pressed.kind == AppCommandKind.ChooseAgent;
		if (pressed.kind == AppCommandKind.ChooseAgent) {
			assert pressed.pane.host == (0 as HostId) && pressed.pane.pane == (2 as PaneId);
		}
		press(eventNodes(root, "onPress")[0]);
		assert commands[6].kind == AppCommandKind.DismissAgentFinder;

		setFinder({ filter: "nothing", picked: null });
		flush();
		assert mockToString(root).includes("No agent matches");
		key(card, "Enter");
		assert commands.length == 7;
	} finally { dispose(); }
}
