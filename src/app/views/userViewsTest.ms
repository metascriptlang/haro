import { remove, writeFile } from "std/fs";
import { mockToString } from "../../../../neon/src/render/host";
import { flush } from "../../../../neon/src/core/runtime";
import { createRoot } from "../../../../neon/src/core/owner";
import { Dispose } from "../../../../neon/src/core/types";
import { close, reload, reloadSettled } from "./reload";
import { UserViews } from "./userViews";
import { shown, sourcesIn, tap, writeBrand } from "./userViewsRig";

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

	writeBrand(s, "mine v5");
	const again = views.reload();
	flush();
	assert again.ok, again.ok ? "" : again.error;
	assert mockToString(root).includes("mine v5"), `a view given again shows: ${mockToString(root)}`;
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
