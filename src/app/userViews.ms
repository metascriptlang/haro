import { exists, readFile, rename, remove, writeFile } from "std/fs";
import { dirname } from "std/fs/path";
import { NeonNode } from "../../../neon/src/render/node";
import { Host, HostNode } from "../../../neon/src/render/hostTypes";
import { Show } from "../../../neon/src/macros/ui/flow";
import { View } from "../../../neon/src/components/primitives";
import { Accessor, Setter, createSignal } from "../../../neon/src/core/signal";
import {
	Diagnostic,
	GuestProgram,
	GuestSlot,
	callGuest,
	closeGuest,
	loadSavedGuest,
	openGuest,
	refreshSavedGuest,
	reloadSavedGuest,
	saveGuest,
} from "../../../neon/src/platform/raiser/native";
import { ProjectOverlay, applyProjectConfig } from "../../../recompiler/src/compiler/options";
import { packagesBeside } from "../config/packages";

export const VIEW_NAMES: string[] = ["brand"];

export interface ViewSources {
	file: string;
	api: string;
	neon: string;
	metascript: string;
}

function guestEntry(s: ViewSources): string {
	const guest = JSON.stringify(`${s.neon}/src/platform/raiser/guest`);
	let text = `import { mountGuest } from ${guest};\n` +
		`import { NeonNode } from ${JSON.stringify(`${s.neon}/src/render/hostTypes`)};\n` +
		`import { HaroViews } from "haro/views";\n` +
		`import { views as written } from "./views";\n` +
		`export { raiserDispatch, raiserDispose } from ${guest};\n` +
		"const views: HaroViews = written;\n" +
		"export function overridden(): string {\n\tconst names: string[] = [];\n";
	for (const name of VIEW_NAMES) {
		text += `\tif (views.${name} !== undefined) { names.push(${JSON.stringify(name)}); }\n`;
	}
	text += "\treturn names.join(\",\");\n}\n";
	for (const name of VIEW_NAMES) {
		text += `export function ${name}(root: int32): void {\n` +
			`\tconst view = views.${name};\n` +
			`\tif (view === undefined) { throw new Error("views.ms gives no ${name} view"); }\n` +
			"\tmountGuest(root, (): NeonNode => view());\n}\n";
	}
	return text;
}

function entryOf(s: ViewSources): string {
	return `${dirname(s.file)}/.haro-views.ms`;
}

function writeChanged(path: string, content: string): Result<void, string> {
	const was = readFile(path);
	if (was.ok && was.value == content) { return Result.ok(null); }
	const temp = `${path}.${Date.now()}.tmp`;
	if (!writeFile(temp, content).ok) { return Result.err(`cannot write ${path}`); }
	if (!rename(temp, path).ok) {
		const _abandoned = remove(temp);
		return Result.err(`cannot write ${path}`);
	}
	return Result.ok(null);
}

function described(diagnostics: Diagnostic[]): string {
	return diagnostics.map((d: Diagnostic): string =>
		`${d.file}${d.line > 0 ? `:${d.line}:${d.column}` : ""}: ${d.message}`).join("\n");
}

export class UserViews {
	sources: ViewSources;
	compiler: GuestProgram | null = null;
	runner: GuestProgram | null = null;
	loaded: boolean = false;
	names: Accessor<string[]>;
	setNames: Setter<string[]>;
	onError: (message: string) => void = (message: string): void => { console.error(message); };

	constructor(sources: ViewSources) {
		this.sources = sources;
		const [names, setNames] = createSignal<string[]>([]);
		this.names = names;
		this.setNames = setNames;
	}
}

// The config's folder is the guest's project and holds its entry, so views.ms and what it imports reload as
// the program's own modules: one outside the entry's folder is a library chunk, which a reload refuses until
// a restart.
// Refresh comes from a host overlay, so the person's build.ms stays as they keep it. Neon's openGuest takes
// no overlay yet (.inbox/neon/2026-11-24-haro-guest-views-need-live-props-and-callback-props.md), so the
// overlay is applied to the interpreter openGuest made, as openGuest applies the project's own config.
function opened(s: ViewSources): Result<GuestProgram, string> {
	const project = dirname(s.file);
	const p = try openGuest({ projectRoot: project, runtimeRoot: s.metascript });
	const overlay: ProjectOverlay = {
		defines: { keys: ["refresh"], values: ["true"] },
		modulePasses: [{ from: `${s.neon}/src/converters`, modulePass: "refreshPass" }],
	};
	const _config = try applyProjectConfig(p.interp.opts, project, overlay);
	return Result.ok(p);
}

export function program(this v: UserViews): GuestProgram {
	const runner = v.runner;
	if (runner === null) { throw new Error("internal: a views slot mounts before views.ms loaded"); }
	return runner;
}

export function close(this v: UserViews): void {
	v.setNames([]);
	for (const p of [v.compiler, v.runner]) { if (p !== null) { closeGuest(p); } }
	v.compiler = null;
	v.runner = null;
	v.loaded = false;
}

// Builds views.ms beside the config and swaps it into the running guest in place, so a mounted view keeps
// its signals; an edit the in-place swap refuses (a changed class layout) reloads fresh. A build that fails
// leaves the last good views running and returns why.
export function reload(this v: UserViews): Result<void, string> {
	const s = v.sources;
	if (!exists(s.file)) {
		v.close();
		return Result.ok(null);
	}
	if (!exists(`${s.neon}/src/platform/raiser/guest.ms`)) {
		return Result.err(`views.ms needs Neon's sources at ${s.neon}, which this build does not carry`);
	}
	try packagesBeside(s.file, s.api);
	try writeChanged(entryOf(s), guestEntry(s));
	if (v.compiler === null) { v.compiler = try opened(s); }
	if (v.runner === null) {
		const runner = try opened(s);
		runner.onError = (message: string): void => { v.onError(message); };
		v.runner = runner;
	}
	const saved = saveGuest(v.compiler as GuestProgram, entryOf(s));
	if (!saved.ok) { return Result.err(described(saved.error)); }
	const runner = v.runner as GuestProgram;
	if (!v.loaded) {
		const first = loadSavedGuest(runner, saved.value);
		if (!first.ok) { return Result.err(described(first.error)); }
		v.loaded = true;
	} else {
		const swapped = refreshSavedGuest(runner, saved.value);
		if (!swapped.ok) {
			const fresh = reloadSavedGuest(runner, saved.value);
			if (!fresh.ok) { return Result.err(described(fresh.error)); }
		}
	}
	const listed = callGuest(runner, "overridden", []);
	if (!listed.ok) { return Result.err(listed.error); }
	const text = listed.value.text();
	v.setNames(text == "" ? [] : text.split(","));
	return Result.ok(null);
}

// The slot gets a View of its own: a GuestSlot whose markers share a parent with a Show's markers makes the
// guest's after-reload handler throw, and the fresh reload after it stops the process
// (.inbox/neon/2026-11-24-haro-guest-views-need-live-props-and-callback-props.md §Slot under Show).
export function Overridable(props: { views: UserViews | null; name: string; fallback: () => NeonNode }): NeonNode {
	const v = props.views;
	if (v === null) { return props.fallback(); }
	const guest: NeonNode = (host: Host, parent: HostNode, before: HostNode | null): void => {
		GuestSlot({ program: v.program(), view: props.name, fallback: props.fallback() })(host, parent, before);
	};
	return <Show when={v.names().includes(props.name)} fallback={props.fallback()}>
		<View style={{ flexDirection: "row", alignItems: "center", flexGrow: 1, minWidth: 0 }}>{guest}</View>
	</Show>;
}
