import { mockHost, mockNode, mockToString, HostNode, render }
	from "../../../../../neon/src/render/host";
import { NeonNode } from "../../../../../neon/src/render/node";
import { Text } from "../../../../../neon/src/components/primitives";
import { element } from "../../../../../neon/src/macros/ui/element";
import { HaroLayout, checkLayout } from "../../../surface/viewLayout";
import { LayoutView } from "./viewLayout";
import { createSignal } from "../../../../../neon/src/core/signal";
import { flush } from "../../../../../neon/src/core/runtime";
import { onCleanup } from "../../../../../neon/src/core/cleanup";

test "an inactive or hidden block does not mount" {
	const root: HaroLayout = { kind: "row", gap: 4, children: [
		{ kind: "column", px: 220, padding: 8, children: [
			{ kind: "block", view: "sessions" },
			{ kind: "block", view: "agents", hidden: true },
		] },
		{ kind: "stack", weight: 2, active: "tasks", children: [
			{ kind: "block", id: "status", view: "status" },
			{ kind: "block", id: "tasks", view: "my-agents" },
		] },
	] };
	assert checkLayout(root, ["my-agents"]).ok;
	const output = mockNode("root");
	const mounted: string[] = [];
	const block = (name: string): NeonNode => {
		mounted.push(name);
		return <Text>{name}</Text>;
	};
	const dispose = render(element(<LayoutView node={root} block={block} />),
		mockHost(), output as unknown as HostNode);
	assert mounted.join(",") == "sessions,my-agents", mockToString(output);
	dispose();
}

test "a stack retains visited blocks across edits until removed" {
	const first: HaroLayout = { kind: "block", id: "a", view: "agents" };
	const second: HaroLayout = { kind: "block", id: "b", view: "sessions" };
	const [tree, setTree] = createSignal<HaroLayout>({
		kind: "stack", active: "a", children: [first, second],
	});
	const events: string[] = [];
	const block = (name: string): NeonNode => {
		events.push(name);
		onCleanup((): void => { events.push(`removed ${name}`); });
		return <Text>{name}</Text>;
	};
	const root = mockNode("root");
	const dispose = render(element(<LayoutView node={tree()} block={block} />),
		mockHost(), root as unknown as HostNode);
	assert events.join(",") == "agents", events.join(",");
	setTree({ kind: "stack", active: "b", children: [second, first] });
	flush();
	assert events.join(",") == "agents,sessions", events.join(",");
	setTree({ kind: "stack", hidden: true, children: [second, first] });
	flush();
	setTree({ kind: "stack", active: "a", children: [first, second] });
	flush();
	assert events.join(",") == "agents,sessions", events.join(",");
	setTree({ kind: "column", children: [first] });
	flush();
	assert events.join(",") == "agents,sessions,removed sessions";
	dispose();
	assert events.join(",") == "agents,sessions,removed sessions,removed agents";
}

test "invalid nested layout fields are refused with the offending location" {
	const cases: HaroLayout[] = [
		{ kind: "block", view: "absent" },
		{ kind: "block", view: "agents", px: 100, weight: 1 },
		{ kind: "block", view: "agents", padding: -1 },
		{ kind: "stack", active: "absent", children: [] },
	];
	for (const node of cases) {
		const root: HaroLayout = { kind: "column", children: [node] };
		const checked = checkLayout(root, []);
		assert !checked.ok && checked.error.includes("layout.children[0]");
	}
}
