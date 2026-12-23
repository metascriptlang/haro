import { cwd } from "std/process";
import { homeDir } from "std/os";
import { ensureDir, realpath, remove, removeAll, writeFile } from "std/fs";
import {
	render, mockHost, mockNode, mockToString, fireEventWith, fireTouch, MockNode, HostNode,
} from "../../../../neon/src/render/host";
import { element } from "../../../../neon/src/macros/ui/element";
import { Text } from "../../../../neon/src/components/primitives";
import { flush } from "../../../../neon/src/core/runtime";
import { neonEvent, eventType } from "../../../../neon/src/render/event";
import { NeonNode } from "../../../../neon/src/render/node";
import { Accessor, accessor, createSignal } from "../../../../neon/src/core/signal";
import { createRoot } from "../../../../neon/src/core/owner";
import { Dispose } from "../../../../neon/src/core/types";
import { Overridable } from "../components/features/views/overridable";
import { close, reload, reloadSettled } from "./reload";
import {
	UserViews, ViewSources, linkClickOf, openLink, watch,
} from "./userViews";
import { HostId, HostPane } from "../../workspace/hosted";
import { PaneId } from "../../workspace/tree";
import { AppCommand, AppCommandKind, SidebarHost } from "../../surface/surface";
import { mockSurface } from "../surfaceTestSupport";
import { useDesktop } from "./desktop";
import { LayoutView } from "../components/layout/viewLayout";
import { ViewTheme } from "../../surface/sidebar";

const PLAIN_THEME: Accessor<ViewTheme> = accessor((): ViewTheme => ({ foreground: "#eeeeee", background: "#111111", accent: "#7aa2f7", dim: "#555555" }));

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

function writeBrand(s: ViewSources, label: string, extra: string = "", name: string = "brand"): void {
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`${extra}\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [count, setCount] = createSignal<int32>(0);\n" +
		"\tconst inc: (e: NeonEvent) => void = (e: NeonEvent): void => { setCount(count() + 1); };\n" +
		`\treturn <View><Text>${label}</Text>\n` +
		"\t\t<Pressable onPress={inc}><Text>{`count ${count()}`}</Text></Pressable></View>;\n" +
		"}\n" +
		`export const views: HaroViews = { ${JSON.stringify(name)}: Brand };\n`;
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
}

function shown(views: UserViews, name: string = "brand"): MockNode {
	const root = mockNode("root");
	const _unmount = render(element(<Overridable views={views} name={name}
		fallback={(): NeonNode => <Text>compiled brand</Text>} />), mockHost(), root as unknown as HostNode);
	return root;
}

test "a named view keeps its count across an edit and a broken edit keeps the last good view" {
	const s = sourcesIn("edits");
	const name = "agent-list,wide";
	writeBrand(s, "mine v1", "", name);
	const views = new UserViews(s);
	const first = views.reload();
	flush();
	assert first.ok, first.ok ? "" : first.error;
	assert first.value.length == 1 && first.value[0] == name;
	const root = shown(views, name);
	assert mockToString(root).includes("mine v1") && !mockToString(root).includes("compiled brand"), mockToString(root);
	tap(root);
	tap(root);
	assert mockToString(root).includes("count 2"), mockToString(root);

	writeBrand(s, "mine v2", "", name);
	const edited = views.reload();
	flush();
	assert edited.ok, edited.ok ? "" : edited.error;
	assert mockToString(root).includes("mine v2"), `the edit shows: ${mockToString(root)}`;
	assert mockToString(root).includes("count 2"), `the count is kept: ${mockToString(root)}`;

	writeBrand(s, "must not mount", `import { HaroLayout } from "haro/views";\n` +
		`export const layout: HaroLayout = { kind: "block", view: "missing" };`, name);
	const badLayout = views.reload();
	flush();
	assert !badLayout.ok && badLayout.error.includes("missing"), badLayout.ok ? "accepted unknown view" : badLayout.error;
	assert mockToString(root).includes("mine v2") && mockToString(root).includes("count 2"), mockToString(root);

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

test "adding and removing For in views.ms keeps the mounted view state" {
	const s = sourcesIn("libraryEdit");
	writeBrand(s, "mine v1");
	const views = new UserViews(s);
	const first = views.reload();
	flush();
	assert first.ok, first.ok ? "" : first.error;
	const root = shown(views);
	tap(root);
	assert mockToString(root).includes("count 1"), mockToString(root);

	writeBrand(s, "{tags()}", "import { For } from \"haro/views\";\n" +
		"function tags(): NeonNode {\n" +
		"\tconst [names, _setNames] = createSignal<string[]>([\"tag v2\"]);\n" +
		"\treturn <For each={names()}>{(name: string): NeonNode => <Text>{name}</Text>}</For>;\n" +
		"}");
	const edited = views.reload();
	flush();
	assert edited.ok, edited.ok ? "" : edited.error;
	assert mockToString(root).includes("tag v2") && mockToString(root).includes("count 1"),
		`adding For keeps the count: ${mockToString(root)}`;
	tap(root);
	assert mockToString(root).includes("count 2"), mockToString(root);

	writeBrand(s, "mine v3");
	const withoutFor = views.reload();
	flush();
	assert withoutFor.ok, withoutFor.ok ? "" : withoutFor.error;
	assert mockToString(root).includes("mine v3") && mockToString(root).includes("count 2"),
		`removing For keeps the count: ${mockToString(root)}`;

	writeBrand(s, "mine v4", "function fail(): int32 { throw new Error(\"views init fails\"); }\nconst failed: int32 = fail();");
	const refused = views.reload();
	flush();
	assert !refused.ok, "an edit that throws while loading was accepted";
	assert mockToString(root).includes("mine v3") && mockToString(root).includes("count 2"),
		`the last good view stays: ${mockToString(root)}`;
	tap(root);
	assert mockToString(root).includes("count 3"), `the last good view still answers: ${mockToString(root)}`;

	if (!writeFile(s.file, "import { HaroViews } from \"haro/views\";\nexport const views: HaroViews = {};\n").ok) {
		throw new Error(`cannot write ${s.file}`);
	}
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const emptied = views.reload();
	flush();
	assert emptied.ok, emptied.ok ? "" : emptied.error;
	assert mockToString(root).includes("compiled brand") && !mockToString(root).includes("mine v3"),
		`dropping the last view brings the compiled one back: ${mockToString(root)}`;
	assert errors.length == 0, errors.join("\n");
	views.close();
}

function host(label: string): SidebarHost {
	return {
		id: 0, label: label, state: "", latency: "", reason: "", header: true, shown: true, live: true,
		sessions: [], agents: [], metadataError: "", tabs: [], home: "/h",
	};
}

function writeSidebar(s: ViewSources, mark: string): void {
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { AppCommandKind } from "haro/surface";\n` +
		"function Side(props: ViewProps): NeonNode {\n" +
		"\tconst h = props.haro;\n" +
		"\tconst [count, setCount] = createSignal<int32>(0);\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => {\n" +
		"\t\tsetCount(count() + 1);\n" +
		"\t\th.run({ kind: AppCommandKind.NewTab, host: null });\n" +
		"\t};\n" +
		`\treturn <View><Text>{\`${mark} \${h.hosts().map((x) => x.label).join(",")}\`}</Text>\n` +
		"\t\t<Pressable onPress={press}><Text>{`pressed ${count()}`}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { sidebar: Side };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
}

test "a views.ms sidebar reads the window's live hosts without remounting, runs its commands, and keeps its state across an edit" {
	const s = sourcesIn("sidebar");
	writeSidebar(s, "v1");
	const views = new UserViews(s);
	const [hosts, setHosts] = createSignal<SidebarHost[]>([host("local")]);
	const ran: string[] = [];
	const h = mockSurface();
	h.hosts = hosts;
	h.run = (command: AppCommand): void => { ran.push(command.kind.toString()); };
	const root = mockNode("root");
	const dispose = createRoot((d: Dispose): Dispose => {
		views.watch(h);
		return d;
	});
	const first = views.reload();
	flush();
	assert first.ok, first.ok ? "" : first.error;
	const _unmount = render(element(<Overridable views={views} name="sidebar"
		fallback={(): NeonNode => <Text>compiled sidebar</Text>} />), mockHost(), root as unknown as HostNode);
	flush();
	assert mockToString(root).includes("v1 local") && !mockToString(root).includes("compiled sidebar"), mockToString(root);

	tap(root);
	assert ran.join(",") == "NewTab", `the press ran ${ran.join(",")}`;
	assert mockToString(root).includes("pressed 1"), mockToString(root);

	setHosts([host("local"), host("rtx")]);
	flush();
	assert mockToString(root).includes("v1 local,rtx"), `the host change shows: ${mockToString(root)}`;
	assert mockToString(root).includes("pressed 1"), `no remount: ${mockToString(root)}`;

	writeSidebar(s, "v2");
	const edited = views.reload();
	flush();
	assert edited.ok, edited.ok ? "" : edited.error;
	assert mockToString(root).includes("v2 local,rtx") && mockToString(root).includes("pressed 1"),
		`the edit shows and keeps its state: ${mockToString(root)}`;
	views.close();
	dispose();
}

test "two blocks of a typed guest component keep independent state when reordered and edited" {
	const s = sourcesIn("instances");
	const source = (edited: boolean): string => {
		return `import { HaroLayout, HaroViews, NeonNode, Pressable, Text, createSignal, defineView } from "haro/views";
interface ChromeProps { footer?: boolean; }
function Chrome(props: ChromeProps): NeonNode {
	const [count, setCount] = createSignal<int32>(0);
	return <Pressable onPress={() => { setCount(count() + 1); }}>
		<Text>{(props.footer ? "foot" : "head") + " ${edited ? "v2" : "v1"}:" + count().toString()}</Text>
	</Pressable>;
}
const chrome = defineView<ChromeProps>("chrome", Chrome);
export const views: HaroViews = { chrome: chrome.render };
const header = chrome.block("header", {});
const footer = chrome.block("footer", { footer: true });
export const layout: HaroLayout = { kind: "column", children: ${edited ? "[footer, header]" : "[header, footer]"} };`;
	};
	const views = new UserViews(s);
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	assert writeFile(s.file, source(false)).ok;
	const first = views.reload();
	assert first.ok, first.ok ? "" : first.error;
	const output = mockNode("root");
	const block = (name: string, input: string): NeonNode => <Overridable views={views}
		name={name} input={input} fallback={(): NeonNode => <Text>fallback</Text>} />;
	flush();
	const layout = () => {
		const current = views.layout();
		if (current === null) { throw new Error("expected two mounted blocks"); }
		return current;
	};
	const dispose = render(element(<LayoutView theme={PLAIN_THEME} node={layout()}
		block={block} />), mockHost(), output as unknown as HostNode);
	try {
		tap(output, 0);
		tap(output, 1);
		tap(output, 1);
		const before = mockToString(output);
		assert before.includes("head v1:1") && before.includes("foot v1:2"), before;
		assert writeFile(s.file, source(true)).ok;
		const next = views.reload();
		assert next.ok, next.ok ? "" : next.error;
		flush();
		const after = mockToString(output);
		assert after.includes("foot v2:2") && after.includes("head v2:1"), after;
		assert after.indexOf("foot v2:2") < after.indexOf("head v2:1"), after;
		tap(output, 0);
		assert mockToString(output).includes("foot v2:3"), mockToString(output);
		assert errors.length == 0, errors.join("\n");
	} finally {
		dispose();
		views.close();
	}
}

test "views.ms handleLink takes a link, passes one to the stock opener, and a throw stops the click with a reason" {
	const s = sourcesIn("links");
	const at: HostPane = { host: 0 as HostId, pane: 2 as PaneId };
	const views = new UserViews(s);
	const opened: string[] = [];
	const click = (uri: string): void => {
		views.openLink(linkClickOf(uri, at), (): void => { opened.push(uri); });
	};
	click("https://before.example");
	assert opened.join(",") == "https://before.example";
	assert writeFile(s.file, `import { LinkAnswer, LinkClick } from "haro/views";
export function handleLink(click: LinkClick): LinkAnswer {
	if (click.uri.includes("throw")) { throw new Error("no viewer for " + click.uri); }
	if (click.kind == "file" && click.path == "/tmp/a b.png" && (click.at.pane as int32) == 2) { return "handled"; }
	return "pass";
}
`).ok;
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const notes: string[] = [];
	views.stockNotify = (title: string, body: string): void => { notes.push(`${title}: ${body}`); };
	const loaded = views.reload();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	click("file://localhost/tmp/a%20b.png");
	click("https://pass.example");
	click("https://throw.example");
	assert opened.join(",") == "https://before.example,https://pass.example", opened.join(",");
	assert errors.length == 1 && errors[0].includes("no viewer for https://throw.example"), errors.join("|");
	assert notes.length == 1 && notes[0].startsWith("Link not opened: "), notes.join("|");
	assert linkClickOf("file://elsewhere/tmp/x", at).path === null;
	assert linkClickOf("https://a.example/x", at).kind == "url";
	writeBrand(s, "no links");
	const relinked = views.reload();
	assert relinked.ok, relinked.ok ? "" : relinked.error;
	click("file://localhost/tmp/a%20b.png");
	assert opened.length == 3, opened.join(",");
	views.close();
}

test "a window layout can use only shipped views without a registry" {
	const s = sourcesIn("layoutOnly");
	assert writeFile(s.file, `import { HaroLayout } from "haro/views";\n` +
		`export const layout: HaroLayout = { kind: "row", children: [` +
		`{ kind: "block", view: "agents", px: 180 }, ` +
		`{ kind: "block", view: "terminals" }] };\n`).ok;
	const views = new UserViews(s);
	const first = views.reload();
	assert first.ok, first.ok ? "" : first.error;
	assert first.value.length == 0, first.value.join(",");
	flush();
	const layout = views.layout();
	assert layout !== null && layout.children?.length == 2, views.layoutText;
	views.close();
	flush();
	assert views.layout() === null;
}

test "with no views.ms the compiled view shows and no guest opens" {
	const s = sourcesIn("none");
	const views = new UserViews(s);
	const loaded = views.reload();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	assert views.runner === null && views.compiler === null;
	assert mockToString(shown(views)).includes("compiled brand");
}

test "the first views load runs after the component body, where a signal write is allowed" {
	const s = sourcesIn("firstLoad");
	const views = new UserViews(s);
	let first: Result<string[], string> | null = null;
	const dispose = createRoot((d: Dispose): Dispose => {
		views.reloadSettled((loaded: Result<string[], string>): void => { first = loaded; });
		return d;
	});
	assert first === null;
	flush();
	const loaded = first;
	assert loaded !== null && loaded.ok;
	dispose();
}

test "a view awaits exec on the person's machine and shows what the program printed" {
	const s = sourcesIn("exec");
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { exec } from "haro/machine";\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"asked nothing\");\n" +
		"\tconst ask = async (): Promise<void> => {\n" +
		"\t\ttry {\n" +
		"\t\t\tconst ran = await exec(\"sh\", [\"-c\", \"echo from the machine; exit 2\"]);\n" +
		"\t\t\tsetSaid(`said ${ran.stdout.trim()} code ${ran.code}`);\n" +
		"\t\t} catch (e) { setSaid(`refused ${e.message}`); }\n" +
		"\t};\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => { const _asking = ask(); };\n" +
		"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = shown(views);
	assert mockToString(root).includes("asked nothing"), mockToString(root);
	tap(root);
	for (let i = 0; i < 250 && !mockToString(root).includes("said") && !mockToString(root).includes("refused"); i++) {
		await sleepAsync(20);
		flush();
	}
	assert mockToString(root).includes("said from the machine code 2"), mockToString(root);
	views.close();
}

test "a view reads and writes a text file over what it read, and is refused a stale write" {
	const s = sourcesIn("files");
	const note = `${s.file.slice(0, s.file.lastIndexOf("/"))}/note.txt`;
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { readTextFile, writeTextFile, home } from "haro/machine";\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"idle\");\n" +
		"\tconst run = async (): Promise<void> => {\n" +
		`\t\tconst path = ${JSON.stringify(note)};\n` +
		"\t\ttry {\n" +
		"\t\tconst before = await readTextFile(path);\n" +
		"\t\tawait writeTextFile(path, \"one\", before);\n" +
		"\t\tconst after = await readTextFile(path);\n" +
		"\t\tlet refused = \"no\";\n" +
		"\t\ttry { await writeTextFile(path, \"two\", \"stale\"); } catch (e) { refused = \"yes\"; }\n" +
		"\t\tsetSaid(`files ${before === null ? \"absent\" : \"present\"} ${after ?? \"\"} refused ${refused} home ${home() != \"\"}`);\n" +
		"\t\t} catch (e) { setSaid(`files failed ${e.message}`); }\n" +
		"\t};\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => { const _running = run(); };\n" +
		"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = shown(views);
	tap(root);
	for (let i = 0; i < 250 && !mockToString(root).includes("files "); i++) {
		await sleepAsync(20);
		flush();
	}
	assert mockToString(root).includes("files absent one refused yes home true"), mockToString(root);
	views.close();
}

test "a view waits on a watched folder and hears the file written there" {
	const s = sourcesIn("watch");
	const dir = `${s.file.slice(0, s.file.lastIndexOf("/"))}/watched`;
	assert ensureDir(dir).ok;
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { watchFolder, unwatchFolder } from "haro/machine";\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"idle\");\n" +
		"\tconst run = async (): Promise<void> => {\n" +
		`\t\tconst dir = ${JSON.stringify(dir)};\n` +
		"\t\tsetSaid(\"watching\");\n" +
		"\t\ttry {\n" +
		"\t\tconst paths = await watchFolder(dir);\n" +
		"\t\tunwatchFolder(dir);\n" +
		"\t\tsetSaid(`heard ${paths.some((p: string): boolean => p.endsWith(\"/fresh.txt\") || p == dir)}`);\n" +
		"\t\t} catch (e) { setSaid(`heard failed ${e.message}`); }\n" +
		"\t};\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => { const _running = run(); };\n" +
		"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = shown(views);
	tap(root);
	for (let i = 0; i < 50 && !mockToString(root).includes("watching"); i++) {
		await sleepAsync(20);
		flush();
	}
	await sleepAsync(200);
	assert writeFile(`${dir}/fresh.txt`, "new").ok;
	for (let i = 0; i < 250 && !mockToString(root).includes("heard"); i++) {
		await sleepAsync(20);
		flush();
	}
	assert mockToString(root).includes("heard true"), mockToString(root);
	views.close();
}

test "a view titles the window and badges the Dock, and gives both back" {
	const s = sourcesIn("desktop");
	const seen: string[] = [];
	useDesktop({
		showTitle: (title: string): void => { seen.push(`title ${title}`); },
		restoreTitle: (): void => { seen.push("title restored"); },
		showBadge: (count: int32): void => { seen.push(`badge ${count}`); },
		restoreBadge: (): void => { seen.push("badge restored"); },
		playSound: (path: string): Result<void, string> => { seen.push(`sound ${path}`); return Result.ok(null); },
		pickFolder: (prompt: string): string | null => null,
	});
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { setWindowTitle, setBadge } from "haro/machine";\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"idle\");\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => {\n" +
		"\t\tsetWindowTitle(\"three agents\");\n" +
		"\t\tsetBadge(\"3\");\n" +
		"\t\tlet refused = \"no\";\n" +
		"\t\ttry { setBadge(\"three\"); } catch (e) { refused = \"yes\"; }\n" +
		"\t\tsetWindowTitle(null);\n" +
		"\t\tsetBadge(null);\n" +
		"\t\tsetSaid(`done refused ${refused}`);\n" +
		"\t};\n" +
		"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = shown(views);
	tap(root);
	assert mockToString(root).includes("done refused yes"), mockToString(root);
	assert seen.join("|") == "title three agents|badge 3|title restored|badge restored", seen.join("|");
	views.close();
	useDesktop(null);
}

test "a view asks for a folder and gets the one picked, or null when the person cancels" {
	const s = sourcesIn("pickFolder");
	const prompts: string[] = [];
	useDesktop({
		showTitle: (title: string): void => {},
		restoreTitle: (): void => {},
		showBadge: (count: int32): void => {},
		restoreBadge: (): void => {},
		playSound: (path: string): Result<void, string> => Result.ok(null),
		pickFolder: (prompt: string): string | null => {
			prompts.push(prompt);
			return prompts.length == 1 ? "/work/haro" : null;
		},
	});
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { pickFolder } from "haro/machine";\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"idle\");\n" +
		"\tconst ask = async (): Promise<void> => {\n" +
		"\t\tconst picked = await pickFolder({ prompt: \"Use\" });\n" +
		"\t\tconst cancelled = await pickFolder();\n" +
		"\t\tsetSaid(`picked ${picked ?? \"nothing\"} then ${cancelled ?? \"nothing\"}`);\n" +
		"\t};\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => { const _asking = ask(); };\n" +
		"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = shown(views);
	tap(root);
	for (let i = 0; i < 250 && !mockToString(root).includes("picked"); i++) {
		await sleepAsync(20);
		flush();
	}
	assert mockToString(root).includes("picked /work/haro then nothing"), mockToString(root);
	assert prompts.join(",") == "Use,Open", prompts.join(",");
	views.close();
	useDesktop(null);
}

test "a view lists the window commands, keys and settings, runs a command by name, is refused a bad one, and reads the window" {
	const s = sourcesIn("commands");
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { commands, command } from "haro/machine";\n` +
		"function Side(props: ViewProps): NeonNode {\n" +
		"\tconst h = props.haro;\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"idle\");\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => {\n" +
		"\t\th.run(command(\"select_tab\", [\"0\", \"2\"]));\n" +
		"\t\tlet refused = \"no\";\n" +
		"\t\ttry { h.run(command(\"select_tab\", [\"0\"])); } catch (e) { refused = \"yes\"; }\n" +
		"\t\tsetSaid(`ran refused ${refused}`);\n" +
		"\t};\n" +
		"\tconst listed = commands();\n" +
		"\tconst tab = listed.find((c) => c.name == \"select_tab\");\n" +
		"\treturn <View><Text>{`${h.window().platform} ${h.window().active} ${tab === undefined ? \"none\" : tab.args.join(\" \")} ${listed.some((c) => c.name == \"new_tab\" && c.optional)} ${h.keys().some((k) => k.keys == \"ctrl+enter\" && k.action == \"toggle_pane_zoom\")} ${h.settings().fontFamily[0]} ${h.settings().palette[1]} ${h.settings().dividerColor ?? \"unset\"}`}</Text>\n" +
		"\t\t<Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { sidebar: Side };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const errors: string[] = [];
	views.onError = (message: string): void => { errors.push(message); };
	const ran: string[] = [];
	const h = mockSurface();
	h.run = (c: AppCommand): void => { ran.push(c.kind == AppCommandKind.SelectTab ? `SelectTab ${c.tab.tab as int32}` : c.kind.toString()); };
	const dispose = createRoot((d: Dispose): Dispose => {
		views.watch(h);
		return d;
	});
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = mockNode("root");
	const _unmount = render(element(<Overridable views={views} name="sidebar"
		fallback={(): NeonNode => <Text>compiled sidebar</Text>} />), mockHost(), root as unknown as HostNode);
	flush();
	assert mockToString(root).includes("darwin true HOST TAB true true Operator Mono #ff0000 unset"), mockToString(root);
	tap(root);
	assert mockToString(root).includes("ran refused yes"), `${mockToString(root)} errors: ${errors.join(" | ")}`;
	assert ran.join(",") == "SelectTab 2", ran.join(",");
	views.close();
	dispose();
}

test "a view reads the text on a pane's screen, and null for a pane that is gone" {
	const s = sourcesIn("paneText");
	const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
		`import { HostId, HostPane, PaneId } from "haro/surface";\n` +
		"function Side(props: ViewProps): NeonNode {\n" +
		"\tconst [said, setSaid] = createSignal<string>(\"idle\");\n" +
		"\tconst paneNamed = (id: int32): HostPane => ({ host: 0 as HostId, pane: id as PaneId });\n" +
		"\tconst ask = async (): Promise<void> => {\n" +
		"\t\tconst shown = await props.haro.paneText(paneNamed(1));\n" +
		"\t\tconst gone = await props.haro.paneText(paneNamed(2));\n" +
		"\t\tsetSaid(`read ${shown ?? \"nothing\"} then ${gone ?? \"nothing\"}`);\n" +
		"\t};\n" +
		"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => { const _asking = ask(); };\n" +
		"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
		"}\n" +
		"export const views: HaroViews = { sidebar: Side };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
	const views = new UserViews(s);
	const h = mockSurface();
	h.paneText = async (at: HostPane): Promise<string | null> => (at.pane as int32) == 1 ? "$ make" : null;
	const dispose = createRoot((d: Dispose): Dispose => {
		views.watch(h);
		return d;
	});
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = mockNode("root");
	const _unmount = render(element(<Overridable views={views} name="sidebar"
		fallback={(): NeonNode => <Text>compiled sidebar</Text>} />), mockHost(), root as unknown as HostNode);
	flush();
	tap(root);
	for (let i = 0; i < 250 && !mockToString(root).includes("read "); i++) {
		await sleepAsync(20);
		flush();
	}
	assert mockToString(root).includes("read $ make then nothing"), mockToString(root);
	views.close();
	dispose();
}

when (macos) {
	test "a view awaits the font families installed on the machine" {
		const s = sourcesIn("fonts");
		const text = `import { HaroViews, NeonNode, NeonEvent, View, Text, Pressable, ViewProps, createSignal } from "haro/views";\n` +
			`import { fonts } from "haro/machine";\n` +
			"function Brand(props: ViewProps): NeonNode {\n" +
			"\tconst [said, setSaid] = createSignal<string>(\"asked nothing\");\n" +
			"\tconst ask = async (): Promise<void> => {\n" +
			"\t\ttry {\n" +
			"\t\t\tconst families = await fonts();\n" +
			"\t\t\tsetSaid(`listed ${families.includes(\"Apple Symbols\")}`);\n" +
			"\t\t} catch (e) { setSaid(`refused ${e.message}`); }\n" +
			"\t};\n" +
			"\tconst press: (e: NeonEvent) => void = (e: NeonEvent): void => { const _asking = ask(); };\n" +
			"\treturn <View><Pressable onPress={press}><Text>{said()}</Text></Pressable></View>;\n" +
			"}\n" +
			"export const views: HaroViews = { brand: Brand };\n";
		if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
		const views = new UserViews(s);
		const loaded = views.reload();
		flush();
		assert loaded.ok, loaded.ok ? "" : loaded.error;
		const root = shown(views);
		tap(root);
		for (let i = 0; i < 250 && !mockToString(root).includes("listed") && !mockToString(root).includes("refused"); i++) {
			await sleepAsync(20);
			flush();
		}
		assert mockToString(root).includes("listed true"), mockToString(root);
		views.close();
	}
}
