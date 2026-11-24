import { cwd } from "std/process";
import { homeDir } from "std/os";
import { ensureDir, realpath, remove, removeAll, writeFile } from "std/fs";
import {
	render, mockHost, mockNode, mockToString, fireEventWith, fireTouch, MockNode, HostNode,
} from "../../../neon/src/render/host";
import { element } from "../../../neon/src/macros/ui/element";
import { Text } from "../../../neon/src/components/primitives";
import { flush } from "../../../neon/src/core/runtime";
import { neonEvent, eventType } from "../../../neon/src/render/event";
import { NeonNode } from "../../../neon/src/render/node";
import { Overridable, UserViews, ViewSources, close, reload } from "./userViews";

let clock = 1000.0;

function nth(n: MockNode, tag: string, index: int32, found: MockNode[]): MockNode | null {
	if (n.tag === tag) { found.push(n); }
	if (found.length > index) { return found[index]; }
	for (const child of n.children) {
		const hit = nth(child, tag, index, found);
		if (hit !== null) { return hit; }
	}
	return null;
}

function tap(root: MockNode): void {
	const hit = nth(root, "pressable", 0, []);
	if (hit === null) { throw new Error(`no pressable in ${mockToString(root)}`); }
	const node = hit as MockNode;
	clock += 10;
	fireTouch(node, "onTouchStart", 10, 10, clock);
	flush();
	clock += 10;
	fireTouch(node, "onTouchEnd", 10, 10, clock);
	flush();
	const click = neonEvent(eventType("onPress"));
	click.pointerOrigin = true;
	fireEventWith(node, "onPress", click);
	flush();
}

function sourcesIn(name: string): ViewSources {
	const root = `${cwd()}/out/userViews/${name}`;
	const _gone = removeAll(root);
	if (!ensureDir(`${root}/config`).ok) { throw new Error(`cannot create ${root}/config`); }
	return {
		file: `${root}/config/views.ms`,
		api: `${cwd()}/assets/haro`,
		neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	};
}

function writeBrand(s: ViewSources, label: string, extra: string = ""): void {
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, createSignal } from "haro/views";\n` +
		`${extra}\n` +
		"function Brand(): NeonNode {\n" +
		"\tconst [count, setCount] = createSignal<int32>(0);\n" +
		"\tconst inc: (e: NeonEvent) => void = (e: NeonEvent): void => { setCount(count() + 1); };\n" +
		`\treturn <View><Text>${label}</Text>\n` +
		"\t\t<Pressable onPress={inc}><Text>{`count ${count()}`}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
}

function shown(views: UserViews): MockNode {
	const root = mockNode("root");
	const _unmount = render(element(<Overridable views={views} name="brand"
		fallback={(): NeonNode => <Text>compiled brand</Text>} />), mockHost(), root as unknown as HostNode);
	return root;
}

test "a views.ms brand replaces the compiled one, keeps its count across an edit, and a broken edit keeps the last good view" {
	const s = sourcesIn("edits");
	writeBrand(s, "mine v1");
	const views = new UserViews(s);
	const first = views.reload();
	flush();
	assert first.ok, first.ok ? "" : first.error;
	const root = shown(views);
	assert mockToString(root).includes("mine v1") && !mockToString(root).includes("compiled brand"), mockToString(root);
	tap(root);
	tap(root);
	assert mockToString(root).includes("count 2"), mockToString(root);

	writeBrand(s, "mine v2");
	const edited = views.reload();
	flush();
	assert edited.ok, edited.ok ? "" : edited.error;
	assert mockToString(root).includes("mine v2"), `the edit shows: ${mockToString(root)}`;
	assert mockToString(root).includes("count 2"), `the count is kept: ${mockToString(root)}`;

	writeBrand(s, "mine v3", "const broken: int32 = \"not a number\";");
	const refused = views.reload();
	flush();
	assert !refused.ok && refused.error.includes("views.ms"), refused.ok ? "a broken edit loaded" : refused.error;
	assert mockToString(root).includes("mine v2") && mockToString(root).includes("count 2"), `the last good view stays: ${mockToString(root)}`;
	tap(root);
	assert mockToString(root).includes("count 3"), `the last good view still answers: ${mockToString(root)}`;

	assert remove(s.file).ok;
	const removed = views.reload();
	flush();
	assert removed.ok, removed.ok ? "" : removed.error;
	assert mockToString(root).includes("compiled brand") && !mockToString(root).includes("mine"), `the compiled brand is back: ${mockToString(root)}`;
	views.close();
}

test "with no views.ms the compiled view shows and no guest opens" {
	const s = sourcesIn("none");
	const views = new UserViews(s);
	const loaded = views.reload();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	assert views.runner === null && views.compiler === null;
	assert mockToString(shown(views)).includes("compiled brand");
}
