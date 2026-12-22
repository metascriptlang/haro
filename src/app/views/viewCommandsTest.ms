import { cwd } from "std/process";
import { homeDir } from "std/os";
import { ensureDir, realpath, removeAll, writeFile } from "std/fs";
import { render, mockHost, mockNode, mockToString, MockNode, HostNode } from "../../../../neon/src/render/host";
import { element } from "../../../../neon/src/macros/ui/element";
import { Text } from "../../../../neon/src/components/primitives";
import { flush } from "../../../../neon/src/core/runtime";
import { NeonNode } from "../../../../neon/src/render/node";
import { Overridable } from "../components/features/views/overridable";
import { close, reload } from "./reload";
import { UserViews, ViewSources, deliver } from "./userViews";

function sourcesIn(name: string): ViewSources {
	const root = `${cwd()}/out/viewCommands/${name}`;
	const _gone = removeAll(root);
	if (!ensureDir(`${root}/config`).ok) { throw new Error(`cannot create ${root}/config`); }
	return {
		file: `${root}/config/views.ms`,
		api: `${cwd()}/assets/haro`,
		neon: realpath(`${cwd()}/../neon`),
		metascript: `${homeDir()}/.metascript`,
	};
}

function writeListener(s: ViewSources, label: string, extra: string = ""): void {
	const text = `import { HaroViews, NeonNode, View, Text, ViewProps, createSignal } from "haro/views";\n` +
		`${extra}\n` +
		"function Brand(props: ViewProps): NeonNode {\n" +
		"\tconst [heard, setHeard] = createSignal<string>(\"nothing\");\n" +
		"\tconst listen = async (): Promise<void> => {\n" +
		"\t\tlet count = 0;\n" +
		"\t\tfor (;;) {\n" +
		"\t\t\tconst command = await props.nextCommand();\n" +
		"\t\t\tcount += 1;\n" +
		"\t\t\tsetHeard(`${command} ${count}`);\n" +
		"\t\t}\n" +
		"\t};\n" +
		"\tconst _listening = listen();\n" +
		`\treturn <View><Text>{\`${label} heard \${heard()}\`}</Text></View>;\n` +
		"}\n" +
		"export const views: HaroViews = { brand: Brand };\n";
	if (!writeFile(s.file, text).ok) { throw new Error(`cannot write ${s.file}`); }
}

async function shows(root: MockNode, text: string): Promise<boolean> {
	for (let i = 0; i < 100 && !mockToString(root).includes(text); i++) {
		await sleepAsync(20);
		flush();
	}
	return mockToString(root).includes(text);
}

test "a view hears the commands sent to it in order, across an edit and a fresh reload, and only while mounted" {
	const s = sourcesIn("listen");
	writeListener(s, "v1");
	const views = new UserViews(s);
	const loaded = views.reload();
	flush();
	assert loaded.ok, loaded.ok ? "" : loaded.error;
	const root = mockNode("root");
	const unmount = render(element(<Overridable views={views} name="brand"
		fallback={(): NeonNode => <Text>compiled brand</Text>} />), mockHost(), root as unknown as HostNode);
	flush();
	assert mockToString(root).includes("v1 heard nothing"), mockToString(root);

	assert views.deliver("brand", "spin").ok && views.deliver("brand", "stop").ok;
	assert await shows(root, "v1 heard stop 2"), mockToString(root);

	writeListener(s, "v2", "class Mark { a: int32 = 0; }\nconst _mark = new Mark();");
	const edited = views.reload();
	flush();
	assert edited.ok, edited.ok ? "" : edited.error;
	assert mockToString(root).includes("v2 heard stop 2"), `the edit keeps the listener: ${mockToString(root)}`;
	assert views.deliver("brand", "again").ok;
	assert await shows(root, "v2 heard again 3"), mockToString(root);

	writeListener(s, "v3", "class Mark { a: int32 = 0; b: int32 = 0; }\nconst _mark = new Mark();");
	const fresh = views.reload();
	flush();
	assert fresh.ok, fresh.ok ? "" : fresh.error;
	assert mockToString(root).includes("v3 heard nothing"), `a fresh guest starts over: ${mockToString(root)}`;
	assert views.deliver("brand", "anew").ok;
	assert await shows(root, "v3 heard anew 1"), `only the fresh listener hears it: ${mockToString(root)}`;

	const absent = views.deliver("sidebar", "refresh");
	assert !absent.ok && absent.error == "sidebar.refresh: views.ms gives no sidebar view", absent.ok ? "sent" : absent.error;
	unmount();
	flush();
	const hidden = views.deliver("brand", "spin");
	assert !hidden.ok && hidden.error == "brand.spin: the brand view is not shown", hidden.ok ? "sent" : hidden.error;
	views.close();
}
