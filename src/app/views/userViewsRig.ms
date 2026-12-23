import { cwd } from "std/process";
import { homeDir } from "std/os";
import { ensureDir, realpath, removeAll, writeFile } from "std/fs";
import {
	render,
	mockHost,
	mockNode,
	mockToString,
	fireEventWith,
	fireTouch,
	MockNode,
	HostNode,
} from "../../../../neon/src/render/host";
import { element } from "../../../../neon/src/macros/ui/element";
import { Text } from "../../../../neon/src/components/primitives";
import { flush } from "../../../../neon/src/core/runtime";
import { neonEvent, eventType } from "../../../../neon/src/render/event";
import { NeonNode } from "../../../../neon/src/render/node";
import { Overridable } from "../components/features/views/overridable";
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

export function tap(root: MockNode, index: int32 = 0): void {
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

export function sourcesIn(name: string): ViewSources {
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

export function writeBrand(s: ViewSources, label: string, extra: string = "", name: string = "brand"): void {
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

export function shown(views: UserViews, name: string = "brand"): MockNode {
	const root = mockNode("root");
	const _unmount = render(element(<Overridable views={views} name={name}
		fallback={(): NeonNode => <Text>compiled brand</Text>} />), mockHost(), root as unknown as HostNode);
	return root;
}
