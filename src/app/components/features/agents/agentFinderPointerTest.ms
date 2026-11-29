import { accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { flush } from "../../../../../../neon/src/core/runtime";
import { element } from "../../../../../../neon/src/macros/ui/element";
import { render } from "../../../../../../neon/src/render/host";
import { createVoidHostWith } from "../../../../../../neon/src/platform/void/host";
import { Pressable, Text, View } from "../../../../../../neon/src/components/primitives";
import { neonEvent } from "../../../../../../neon/src/render/event";
import { DevNode } from "../../../../../../neon/src/devtools/driver";
import { Scene2D } from "../../../../../../void/src/void2d/node";
import { create } from "../../../../../../void/src/void2d/scene";
import { rgba } from "../../../../../../void/src/void2d/types";
import { DEFAULT_FONT } from "../../../../../../void/src/void2d/font";
import {
	AgentFinderView, AppCommand, AppCommandKind, ProgramNeed, ProgramState, SidebarAgent, SidebarHost,
} from "../../../../surface/surface";
import { mockSurface } from "../../../surfaceTestSupport";
import { registerChromeFont } from "../../ui/chromeText";
import { AgentFinder } from "./agentFinder";

function agent(pane: int32, title: string, session: int32, state: ProgramState = ProgramState.Idle): SidebarAgent {
	return {
		id: "", pane: pane, session: session, sessionName: session == 1 ? "haro" : "neon",
		repo: "", title: title, app: "Codex", state: state, need: ProgramNeed.None,
		progress: -1, message: "", focused: false,
	};
}

function textNode(n: DevNode, text: string): DevNode | null {
	if (n.tag == "text" && n.text == text) { return n; }
	for (const c of n.children) {
		const found = textNode(c, text);
		if (found !== null) { return found; }
	}
	return null;
}

test "the finder on the void host survives a hovered row leaving, keys and a press" {
	registerChromeFont();
	const [finder, setFinder] = createSignal<AgentFinderView | null>(null);
	const h = mockSurface();
	const local = (agents: SidebarAgent[]): SidebarHost[] => [{
		id: 0, label: "local", state: "", latency: "", reason: "", header: false,
		shown: true, live: true, sessions: [], metadataError: "", tabs: [], home: "",
		agents: agents,
	}];
	const [hosts, setHosts] = createSignal<SidebarHost[]>(local([agent(1, "tests", 1), agent(2, "docs", 2), agent(3, "deploy", 2)]));
	h.hosts = hosts;
	h.agentFinder = finder;
	const commands: AppCommand[] = [];
	h.run = (c: AppCommand): void => {
		commands.push(c);
		const f = finder();
		match (c.kind) {
			AppCommandKind.FilterAgents => { setFinder({ filter: c.filter, picked: 0 }); },
			AppCommandKind.StepAgent => { if (f !== null) { setFinder({ ...f, picked: f.picked + c.by }); } },
			AppCommandKind.ChooseAgent | AppCommandKind.DismissAgentFinder => { setFinder(null); },
			_ => {},
		}
	};
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	render(element(<View style={{ flexGrow: 1 }}><AgentFinder haro={h} /></View>), vh.host, vh.root);
	setFinder({ filter: "", picked: 0 });
	flush();
	vh.layout(900.0, 600.0);
	const docs = textNode(vh.snapshot(), "docs");
	assert docs !== null;
	if (docs === null) { return; }
	const x = docs.x + 4.0;
	const y = docs.y + docs.h / 2.0;
	vh.pointerMove(x, y, 0, false);
	flush();
	for (let i = 0; i < 6; i++) {
		const blocked = i % 2 == 0 ? ProgramState.Blocked : ProgramState.Idle;
		setHosts(local([agent(1, "tests", 1), agent(2, "docs", 2, blocked), agent(3, "deploy", 2)]));
		flush();
		vh.layout(900.0, 600.0);
		vh.pointerMove(x, y + (i as float32), 0, false);
		flush();
	}
	vh.textInput("t");
	flush();
	assert commands.some((c: AppCommand): boolean => c.kind == AppCommandKind.FilterAgents && c.filter == "t"),
		commands.map((c: AppCommand): string => c.kind.toString()).join(", ");
	vh.layout(900.0, 600.0);
	vh.pointerMove(x + 1.0, y, 0, false);
	flush();
	const down = neonEvent("keydown");
	down.code = "ArrowDown";
	vh.keyDown(down);
	flush();
	vh.layout(900.0, 600.0);
	vh.pointerMove(x + 2.0, y, 0, false);
	flush();
	const tests = textNode(vh.snapshot(), "tests");
	assert tests !== null;
	if (tests === null) { return; }
	vh.pointerDown(tests.x + 4.0, tests.y + 2.0, 1);
	vh.pointerUp(tests.x + 4.0, tests.y + 2.0, 1);
	flush();
	vh.layout(900.0, 600.0);
	vh.pointerMove(x + 3.0, y, 0, false);
	flush();
	assert commands.some((c: AppCommand): boolean => c.kind == AppCommandKind.ChooseAgent),
		commands.map((c: AppCommand): string => c.kind.toString()).join(", ");
}

test "a press on a row closes the finder while another pressable lives beside it" {
	registerChromeFont();
	const [finder, setFinder] = createSignal<AgentFinderView | null>({ filter: "", picked: 0 });
	const h = mockSurface();
	h.hosts = accessor((): SidebarHost[] => [{
		id: 0, label: "local", state: "", latency: "", reason: "", header: false,
		shown: true, live: true, sessions: [], metadataError: "", tabs: [], home: "",
		agents: [agent(1, "tests", 1), agent(2, "docs", 2)],
	}]);
	h.agentFinder = finder;
	const chosen: AppCommand[] = [];
	h.run = (c: AppCommand): void => {
		chosen.push(c);
		if (c.kind == AppCommandKind.ChooseAgent || c.kind == AppCommandKind.DismissAgentFinder) {
			setFinder(null);
			flush();
		}
	};
	const vh = createVoidHostWith(Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)), DEFAULT_FONT);
	render(element(<View style={{ flexGrow: 1 }}>
		<Pressable onPress={(): void => {}}><Text>beside</Text></Pressable>
		<AgentFinder haro={h} />
	</View>), vh.host, vh.root);
	flush();
	vh.layout(900.0, 600.0);
	const docs = textNode(vh.snapshot(), "docs");
	assert docs !== null;
	if (docs === null) { return; }
	vh.pointerDown(docs.x + 4.0, docs.y + 2.0, 1);
	vh.pointerUp(docs.x + 4.0, docs.y + 2.0, 1);
	flush();
	assert finder() === null;
	assert chosen.some((c: AppCommand): boolean => c.kind == AppCommandKind.ChooseAgent);
}
