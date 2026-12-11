import { MockNode, mockHost, mockNode, mockToString, HostNode, render }
	from "../../../../../neon/src/render/host";
import { NeonNode } from "../../../../../neon/src/render/node";
import { Text } from "../../../../../neon/src/components/primitives";
import { element } from "../../../../../neon/src/macros/ui/element";
import { HaroLayout, checkLayout } from "../../../surface/viewLayout";
import { ViewTheme } from "../../../surface/sidebar";
import { LayoutView } from "./viewLayout";
import { Accessor, accessor, createSignal } from "../../../../../neon/src/core/signal";
import { flush } from "../../../../../neon/src/core/runtime";
import { onCleanup } from "../../../../../neon/src/core/cleanup";

const PLAIN_THEME: Accessor<ViewTheme> = accessor((): ViewTheme => ({ foreground: "#eeeeee", background: "#111111", accent: "#7aa2f7", dim: "#555555" }));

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
	const dispose = render(element(<LayoutView theme={PLAIN_THEME} node={root} block={block} />),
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
	const dispose = render(element(<LayoutView theme={PLAIN_THEME} node={tree()} block={block} />),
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

test "a stack falls back to the first visible child while its active child is hidden" {
	const first: HaroLayout = { kind: "block", id: "a", view: "agents", background: "#112233" };
	const second: HaroLayout = { kind: "block", id: "b", view: "sessions", background: "#223344" };
	const layout = (hidden: boolean): HaroLayout => ({
		kind: "stack", active: "b", children: [first, { ...second, hidden }],
	});
	const [tree, setTree] = createSignal<HaroLayout>(layout(true));
	const root = mockNode("root");
	const mounted: string[] = [];
	const block = (name: string, input: string): NeonNode => {
		mounted.push(name);
		return <Text>{name}</Text>;
	};
	const dispose = render(element(<LayoutView theme={PLAIN_THEME} node={tree()} block={block} />),
		mockHost(), root as unknown as HostNode);
	try {
		assert checkLayout(layout(true), []).ok;
		assert mounted.join(",") == "agents", `mounted: ${mounted.join(",")}`;
		setTree(layout(false));
		flush();
		assert flatMock(root).some(n => n.style?.backgroundColor == "#223344" && n.style?.display == "flex");
		setTree(layout(true));
		flush();
		assert flatMock(root).some(n => n.style?.backgroundColor == "#112233" && n.style?.display == "flex");
		assert flatMock(root).some(n => n.style?.backgroundColor == "#223344" && n.style?.display == "none");
		assert mounted.join(",") == "agents,sessions", `mounted: ${mounted.join(",")}`;
	} finally { dispose(); }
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

function flatMock(n: MockNode): MockNode[] {
	const out: MockNode[] = [n];
	for (const c of n.children) { for (const x of flatMock(c)) { out.push(x); } }
	return out;
}

test "minSize and maxSize reject non-finite negative and inverted bounds at the offending location" {
	const cases: HaroLayout[] = [
		{ kind: "block", view: "sessions", minSize: -1 },
		{ kind: "block", view: "sessions", maxSize: -1 },
		{ kind: "block", view: "sessions", minSize: Infinity },
		{ kind: "block", view: "sessions", maxSize: NaN },
		{ kind: "block", view: "sessions", minSize: 200, maxSize: 100 },
	];
	for (const node of cases) {
		const root: HaroLayout = { kind: "column", children: [node] };
		const r = checkLayout(root, []);
		assert !r.ok && r.error.includes("layout.children[0]"),
			`expected error at layout.children[0], got: ${r.ok ? "ok" : r.error}`;
	}
}

test "minSize on a row child maps to minWidth; on a column child to minHeight; unset preserves defaults" {
	const block = (name: string): NeonNode => <Text>{name}</Text>;

	const rowLayout: HaroLayout = { kind: "row", children: [
		{ kind: "block", view: "sessions", minSize: 100, maxSize: 300 },
	] };
	assert checkLayout(rowLayout, []).ok;
	const rowOut = mockNode("root");
	const d1 = render(element(<LayoutView theme={PLAIN_THEME} node={rowLayout} block={block} />),
		mockHost(), rowOut as unknown as HostNode);
	const rowHit = flatMock(rowOut).filter(n =>
		n.tag == "view" && n.style !== null &&
		n.style.minWidth === 100 && n.style.maxWidth === 300 &&
		n.style.minHeight === 0 && n.style.maxHeight === null);
	assert rowHit.length == 1, `expected one row-child view with minWidth 100; tree: ${mockToString(rowOut)}`;
	d1();

	const colLayout: HaroLayout = { kind: "column", children: [
		{ kind: "block", view: "sessions", minSize: 50, maxSize: 200 },
	] };
	assert checkLayout(colLayout, []).ok;
	const colOut = mockNode("root");
	const d2 = render(element(<LayoutView theme={PLAIN_THEME} node={colLayout} block={block} />),
		mockHost(), colOut as unknown as HostNode);
	const colHit = flatMock(colOut).filter(n =>
		n.tag == "view" && n.style !== null &&
		n.style.minHeight === 50 && n.style.maxHeight === 200 &&
		n.style.minWidth === 0 && n.style.maxWidth === null);
	assert colHit.length == 1, `expected one col-child view with minHeight 50; tree: ${mockToString(colOut)}`;
	d2();

	const noSizeLayout: HaroLayout = { kind: "row", children: [
		{ kind: "block", view: "sessions" },
	] };
	const noOut = mockNode("root");
	const d3 = render(element(<LayoutView theme={PLAIN_THEME} node={noSizeLayout} block={block} />),
		mockHost(), noOut as unknown as HostNode);
	const noHit = flatMock(noOut).filter(n =>
		n.tag == "view" && n.style !== null &&
		n.style.minWidth === 0 && n.style.maxWidth === null &&
		n.style.minHeight === 0 && n.style.maxHeight === null);
	assert noHit.length >= 2, `expected both views to keep default bounds; tree: ${mockToString(noOut)}`;
	d3();
}

test "a stack node is bounded by its parent row; its body children have no axis bound" {
	const sBlock = (name: string): NeonNode => <Text>{name}</Text>;
	const stackLayout: HaroLayout = { kind: "row", children: [
		{ kind: "stack", id: "s", minSize: 50, maxSize: 400, active: "a", children: [
			{ kind: "block", id: "a", view: "sessions", maxSize: 10 },
		] },
	] };
	assert checkLayout(stackLayout, []).ok;
	const sOut = mockNode("root");
	const sd = render(element(<LayoutView theme={PLAIN_THEME} node={stackLayout} block={sBlock} />), mockHost(), sOut as unknown as HostNode);
	const stackHit = flatMock(sOut).filter(n => n.tag == "view" && n.style !== null && n.style.minWidth === 50 && n.style.maxWidth === 400);
	assert stackHit.length == 1, "expected stack view bounded by row (minWidth 50, maxWidth 400)";
	const wrongBound = flatMock(sOut).filter(n => n.tag == "view" && n.style !== null && n.style.maxHeight === 10);
	assert wrongBound.length == 0, "active stack child must not have maxHeight 10 from its maxSize";
	sd();
}

test "a theme colour name in a layout paints with the window's theme" {
	const block = (name: string): NeonNode => <Text>{name}</Text>;
	const [theme, setTheme] = createSignal<ViewTheme>({ foreground: "#eeeeee", background: "#111111", accent: "#7aa2f7", dim: "#555555" });
	const root: HaroLayout = { kind: "column", background: "accent", border: { width: 1, color: "dim" },
		children: [{ kind: "block", view: "sessions" }] };
	const shown = mockNode("root");
	const dispose = render(element(<LayoutView node={root} block={block} theme={theme} />),
		mockHost(), shown as unknown as HostNode);
	const painted = (): number => flatMock(shown).filter(n => n.tag == "view" && n.style !== null &&
		n.style.backgroundColor == theme().accent && n.style.borderColor == theme().dim).length;
	assert painted() == 1, mockToString(shown);
	setTheme({ ...theme(), accent: "#ff9e64" });
	flush();
	assert painted() == 1, mockToString(shown);
	dispose();
}
