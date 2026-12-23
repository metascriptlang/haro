import { ensureDir, writeFile } from "std/fs";
import { mockToString } from "../../../../neon/src/render/host";
import { flush } from "../../../../neon/src/core/runtime";
import { close, reload } from "./reload";
import { UserViews } from "./userViews";
import { useDesktop } from "./desktop";
import { shown, sourcesIn, tap } from "./userViewsRig";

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
