import { createSignal } from "../../../../../neon/src/core/signal";
import { flush } from "../../../../../neon/src/core/runtime";
import { element } from "../../../../../neon/src/macros/ui/element";
import { Style } from "../../../../../neon/src/render/style";
import {
	HostNode, mockHost, mockNode, mockToString, render,
} from "../../../../../neon/src/render/host";
import { ProgramState } from "../../../vt/programStatus";
import { CHROME_ALERT, CHROME_DONE, CHROME_IDLE } from "../../theme";
import { stylesIn } from "../features/workspace/chromeTestSupport";
import { AgentStatus, SPINNER_FRAMES, spinFrameAt } from "./marks";

test "a pane's state mark is the agents' mark: a turning arc for working, a dot for done and a ring for idle" {
	const [state, setState] = createSignal<ProgramState>(ProgramState.Idle);
	const root = mockNode("root");
	const dispose = render(
		element(<AgentStatus state={state()} showLabel={true} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert stylesIn(root).some((s: Style): boolean =>
			s.borderColor == CHROME_IDLE), mockToString(root);
		assert !stylesIn(root).some((s: Style): boolean =>
			s.transform?.startsWith("rotate(") ?? false);
		setState(ProgramState.Working);
		flush();
		assert stylesIn(root).some((s: Style): boolean =>
			s.transform?.startsWith("rotate(") ?? false);
		assert !mockToString(root).includes(SPINNER_FRAMES[0]);
		setState(ProgramState.Done);
		flush();
		assert stylesIn(root).some((s: Style): boolean =>
			s.backgroundColor == CHROME_DONE);
	} finally { dispose(); }
}

test "every spinner reads its turn from one clock, so spinners mounted apart turn together" {
	let step: float64 = 1;
	while (spinFrameAt(step) == 0 && step < 60000) { step += 1; }
	assert spinFrameAt(0) == 0 && spinFrameAt(step - 1) == 0 &&
		spinFrameAt(step) == 1, `step ${step}`;
	assert spinFrameAt(step * SPINNER_FRAMES.length) == 0;
	const now = 1765000000000.0;
	assert spinFrameAt(now) == spinFrameAt(now - (now % step) + step / 2);
}

test "a blocked or failed agent says it needs you on a tinted pill" {
	const [state, setState] = createSignal<ProgramState>(ProgramState.Blocked);
	const root = mockNode("root");
	const dispose = render(
		element(<AgentStatus state={state()} showLabel={true} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert mockToString(root).includes("Needs you"), mockToString(root);
		assert stylesIn(root).some((s: Style): boolean => {
			const fill = s.backgroundColor ?? "";
			return fill.startsWith(CHROME_ALERT) &&
				fill.length > CHROME_ALERT.length && (s.borderRadius ?? 0) > 0;
		}), "Needs you sits on a translucent alert tint";
		setState(ProgramState.Error);
		flush();
		assert mockToString(root).includes("Needs you");
		setState(ProgramState.Done);
		flush();
		assert !mockToString(root).includes("Needs you");
	} finally { dispose(); }
}
