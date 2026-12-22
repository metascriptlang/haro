import { cwd } from "std/process";
import { homeDir } from "std/os";
import { ensureDir, realpath, removeAll, writeFile } from "std/fs";
import {
	render, mockHost, mockNode, mockToString, fireEventWith, fireTouch, MockNode, HostNode,
} from "../../../../neon/src/render/host";
import { element } from "../../../../neon/src/macros/ui/element";
import { Text } from "../../../../neon/src/components/primitives";
import { flush } from "../../../../neon/src/core/runtime";
import { neonEvent, eventType } from "../../../../neon/src/render/event";
import { NeonNode } from "../../../../neon/src/render/node";
import { Overridable, PopupSlot } from "../components/features/views/overridable";
import { close, reload } from "./reload";
import { UserViews, ViewSources } from "./userViews";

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

function tap(root: MockNode, index: int32 = 0): void {
	const hit = nth(root, "pressable", index, []);
	if (hit === null) { throw new Error(`no pressable at index ${index} in ${mockToString(root)}`); }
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
	const root = `${cwd()}/out/guestPopup/${name}`;
	const _gone = removeAll(root);
	if (!ensureDir(`${root}/config`).ok) { throw new Error(`cannot create ${root}/config`); }
	return {
		file: `${root}/config/views.ms`,
		api: `${cwd()}/assets/haro`,
		neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	};
}

function writePopupSrc(s: ViewSources): void {
	const src = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal, openOverlay, closeOverlay } from "haro/views";
function Sample(props: ViewProps): NeonNode {
\tconst [ids, setIds] = createSignal<string[]>([]);
\tconst [refused, setRefused] = createSignal<string>("idle");
\tconst open: (e: NeonEvent) => void = (e: NeonEvent): void => {
\t\tconst id = openOverlay({ view: "sample" });
\t\tsetIds([...ids(), id]);
\t};
\tconst closeLast: (e: NeonEvent) => void = (e: NeonEvent): void => {
\t\tconst current = ids();
\t\tif (current.length == 0) { return; }
\t\tconst last = current[current.length - 1];
\t\tcloseOverlay(last);
\t\tsetIds(current.slice(0, current.length - 1));
\t};
\tconst tryBad: (e: NeonEvent) => void = (e: NeonEvent): void => {
\t\tlet result = "no";
\t\ttry { openOverlay({ view: "nonexistent" }); } catch (e) { result = "yes"; }
\t\tsetRefused(result);
\t};
\treturn <View>
\t\t<Text>{"ids " + ids().join(",")}</Text>
\t\t<Text>{"refused " + refused()}</Text>
\t\t<Pressable onPress={open}><Text>open</Text></Pressable>
\t\t<Pressable onPress={closeLast}><Text>close</Text></Pressable>
\t\t<Pressable onPress={tryBad}><Text>bad</Text></Pressable>
\t</View>;
}
export const views: HaroViews = { sample: Sample };
`;
	if (!writeFile(s.file, src).ok) { throw new Error(`cannot write ${s.file}`); }
}

function writeMountPopupSrc(s: ViewSources): void {
	const src = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, openOverlay, closeOverlay } from "haro/views";
function Pop(props: ViewProps): NeonNode {
\treturn <Pressable onPress={(e: NeonEvent): void => {
\t\tconst id = props.popupId;
\t\tif (id !== null) { closeOverlay(id); }
\t}}><Text>{(props.popupId ?? "no-id") + "," + (props.input ?? "no-input")}</Text></Pressable>;
}
function Launcher(props: ViewProps): NeonNode {
\tconst open: (e: NeonEvent) => void = (e: NeonEvent): void => {
\t\tconst _id = openOverlay({ view: "pop", input: "test-input", kind: "popup", at: { x: 40, y: 50 } });
\t};
\treturn <Pressable onPress={open}><Text>launch</Text></Pressable>;
}
export const views: HaroViews = { pop: Pop, launcher: Launcher };
`;
	if (!writeFile(s.file, src).ok) { throw new Error(`cannot write ${s.file}`); }
}

function writeOtherOnlySrc(s: ViewSources): void {
	const src = `import { HaroViews, NeonNode, View, Text, ViewProps } from "haro/views";
function Other(props: ViewProps): NeonNode {
\treturn <Text>other-only</Text>;
}
export const views: HaroViews = { other: Other };
`;
	if (!writeFile(s.file, src).ok) { throw new Error(`cannot write ${s.file}`); }
}

function writeBrokenInitSrc(s: ViewSources, id: string): void {
	const src = "import { HaroViews, openOverlay, closeOverlay } from \"haro/views\";\n" +
		`function fail(): int32 {\n` +
		`\ttry { closeOverlay(${JSON.stringify(id)}); } catch (e) {}\n` +
		`\ttry { openOverlay({ view: "sample" }); } catch (e) {}\n` +
		`\tthrow new Error("init fails");\n}\n` +
		"const failed: int32 = fail();\n" +
		"export const views: HaroViews = {};\n";
	if (!writeFile(s.file, src).ok) { throw new Error(`cannot write ${s.file}`); }
}

function shown(views: UserViews, name: string = "sample", input: string = "{}"): MockNode {
	const root = mockNode("root");
	const _unmount = render(element(<Overridable views={views} name={name} input={input}
		fallback={(): NeonNode => <Text>no guest</Text>} />), mockHost(), root as unknown as HostNode);
	return root;
}

function popupShown(views: UserViews, id: string, name: string, input: string): MockNode {
	const root = mockNode("root");
	const _unmount = render(element(<PopupSlot views={views} id={id} name={name} input={input}
		fallback={(): NeonNode => <Text>no popup</Text>} />), mockHost(), root as unknown as HostNode);
	return root;
}

test "a guest opens a registered popup twice with distinct ids, closes from top down, and the bridge is absent until a guest loads" {
	const s = sourcesIn("popup");
	writePopupSrc(s);
	const views = new UserViews(s);

	assert views.popups().length == 0, "popups empty before guest loads";

	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;

	const root = shown(views);
	flush();

	tap(root, 0);
	const e1 = views.popups();
	assert e1.length == 1, `expected 1 entry after first open, got ${e1.length}`;
	const id1 = e1[0].id;
	const asked = e1[0].overlay;
	assert asked.view == "sample" && asked.input == "{}" && asked.kind == "dialog" && !asked.modal && asked.framed &&
		asked.width == 420 && asked.height == 0.85 && asked.at === null, JSON.stringify(e1[0]);

	tap(root, 0);
	const e2 = views.popups();
	assert e2.length == 2, `expected 2 entries after second open, got ${e2.length}`;
	const id2 = e2[1].id;
	assert id1 != id2, `ids must be distinct: ${id1} ${id2}`;
	assert mockToString(root).includes(id2), `id2 roundtrips through guest ui: ${mockToString(root)}`;

	tap(root, 1);
	const e3 = views.popups();
	assert e3.length == 1 && e3[0].id == id1, `id1 should remain: ${JSON.stringify(e3)}`;

	tap(root, 1);
	assert views.popups().length == 0, "empty after all closes";

	tap(root, 2);
	assert mockToString(root).includes("refused yes"), `unknown view refused: ${mockToString(root)}`;
	assert views.popups().length == 0, "entries unchanged after rejected open";

	views.close();
	assert views.popups().length == 0, "popups empty after views.close()";
}

test "mountPopup passes popupId and input to the view independently of mountView" {
	const s = sourcesIn("mountPopup");
	writeMountPopupSrc(s);
	const views = new UserViews(s);

	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;

	const launcherRoot = shown(views, "launcher");
	flush();

	tap(launcherRoot, 0);
	const e1 = views.popups();
	assert e1.length == 1, `expected 1 popup entry, got ${e1.length}`;
	const id = e1[0].id;
	const asked = e1[0].overlay;
	assert asked.view == "pop" && asked.input == "test-input" && asked.kind == "popup" &&
		asked.at?.x == 40 && asked.at?.y == 50, JSON.stringify(e1[0]);

	const popRoot = popupShown(views, id, e1[0].overlay.view, e1[0].overlay.input);
	flush();
	assert mockToString(popRoot).includes(`${id},test-input`),
		`mountPopup passes popupId and input: ${mockToString(popRoot)}`;

	const plainRoot = shown(views, "pop", e1[0].overlay.input);
	flush();
	assert mockToString(plainRoot).includes("no-id,test-input"),
		`mountView does not pass popupId: ${mockToString(plainRoot)}`;
	tap(popRoot);
	assert views.popups().length == 0, "mounted popup closes itself";

	views.close();
}

test "a successful reload that removes a view clears its open popups" {
	const s = sourcesIn("stalePopup");
	writePopupSrc(s);
	const views = new UserViews(s);

	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;

	const root = shown(views);
	flush();

	tap(root, 0);
	assert views.popups().length == 1 && views.popups()[0].overlay.view == "sample",
		`popup opened before removal: ${JSON.stringify(views.popups())}`;

	writeOtherOnlySrc(s);
	const reloaded = views.reload();
	flush();
	assert reloaded.ok, reloaded.ok ? "" : reloaded.error;
	assert reloaded.value.includes("other") && !reloaded.value.includes("sample"),
		`sample removed from registry: ${reloaded.value.join(",")}`;
	assert views.popups().length == 0,
		`stale popup for removed view cleared: ${JSON.stringify(views.popups())}`;

	views.close();
}

test "a failed reload leaves open popup entries and last-good names unchanged" {
	const s = sourcesIn("failedReload");
	writePopupSrc(s);
	const views = new UserViews(s);

	try {
		const loaded = views.reload();
		flush();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const root = shown(views);
		flush();
		tap(root, 0);
		const before = views.popups();
		assert before.length == 1, `popup opened: ${before.length}`;
		const id = before[0].id;

		writeBrokenInitSrc(s, id);
		const refused = views.reload();
		flush();
		assert !refused.ok && refused.error.includes("init fails"),
			refused.ok ? "broken candidate was accepted" : refused.error;
		assert JSON.stringify(views.popups()) == JSON.stringify(before),
			`popup preserved after failed reload: ${JSON.stringify(views.popups())}`;
		assert views.names().includes("sample"),
			`last-good names preserved: ${views.names().join(",")}`;

		tap(root, 1);
		assert views.popups().length == 0, "last-good view can still close its popup";
		tap(root, 0);
		assert views.popups().length == 1 && views.popups()[0].id == "p1",
			`last-good view can still open the next popup: ${JSON.stringify(views.popups())}`;
	} finally {
		views.close();
	}
}

test "views.close clears a non-empty popup stack" {
	const s = sourcesIn("closeStack");
	writePopupSrc(s);
	const views = new UserViews(s);

	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;

	const root = shown(views);
	flush();

	tap(root, 0);
	tap(root, 0);
	assert views.popups().length == 2, `two popups open: ${views.popups().length}`;
	assert views.names().includes("sample");

	views.close();
	flush();
	assert views.popups().length == 0, "close clears non-empty popup stack";
	assert views.names().length == 0, "close clears names";
}
