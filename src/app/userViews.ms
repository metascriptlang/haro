import { exists, readFile, rename, remove, writeFile } from "std/fs";
import { dirname } from "std/fs/path";
import { NeonNode } from "../../../neon/src/render/node";
import { Host, HostNode } from "../../../neon/src/render/hostTypes";
import { Show } from "../../../neon/src/macros/ui/flow";
import { View } from "../../../neon/src/components/primitives";
import { Style } from "../../../neon/src/render/style";
import { Accessor, Setter, createSignal, untrack } from "../../../neon/src/core/signal";
import { createEffect, onSettled } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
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
import {
	RaiserValue, boxInt, boxString, boxVoid, hostPromise, hostPromiseValue, hostString, implementRoutine,
	rejectHostPromise, resolveHostPromise, unboxInt, unboxString,
} from "../../../recompiler/src/embed/index";
import { AppCommand, HaroSurface, HostPane, SurfaceMetrics, SurfaceValue } from "../surface/surface";
import { VIEW_NAMES } from "../command/command";
import { packagesBeside } from "../config/packages";
import { awaitCommand, closeInbox, closeInboxes, deliverCommand, openInbox, registerViewApi } from "./viewApi";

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
		`import { onCleanup } from ${JSON.stringify(`${s.neon}/src/core/cleanup`)};\n` +
		`import { HaroViews } from "haro/views";\n` +
		`import { closeInbox, haroSurface, nextCommand, openInbox } from "haro/surface";\n` +
		`import { views as written } from "./views";\n` +
		`export { raiserDispatch, raiserDispose } from ${guest};\n` +
		`export { haroChanged } from "haro/surface";\n` +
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
			"\tmountGuest(root, (): NeonNode => {\n" +
			`\t\tconst inbox = openInbox(${JSON.stringify(name)});\n` +
			"\t\tonCleanup((): void => { closeInbox(inbox); });\n" +
			"\t\treturn view({ haro: haroSurface(), nextCommand: (): Promise<string> => nextCommand(inbox) });\n" +
			"\t});\n}\n";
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
	surface: HaroSurface | null = null;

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

function wrapped<T>(value: T): string {
	const w: SurfaceValue<T> = { value: value };
	return JSON.stringify(w);
}

function read(h: HaroSurface, name: string, arg: string): string {
	return match (name) {
		"hosts" => wrapped(h.hosts()),
		"titleBar" => wrapped(h.titleBar()),
		"sidebarCols" => wrapped(h.sidebarCols()),
		"sidebarShown" => wrapped(h.sidebarShown()),
		"theme" => wrapped(h.theme()),
		"frame" => wrapped(h.frame()),
		"closePrompt" => wrapped(h.closePrompt()),
		"hostDialog" => wrapped(h.hostDialog()),
		"tabRename" => wrapped(h.tabRename()),
		"agentFinder" => wrapped(h.agentFinder()),
		"resume" => wrapped(h.resume()),
		"window" => wrapped(h.window()),
		"keys" => wrapped(h.keys()),
		"metrics" => {
			const m: SurfaceMetrics = {
				fontSize: h.metrics.fontSize(), fontFamily: h.metrics.fontFamily(),
				cellWidth: h.metrics.cellWidth(), rowHeight: h.metrics.rowHeight(),
			};
			return wrapped(m);
		},
		"notice" => wrapped(h.notice(paneOf(arg))),
		"paneBackground" => wrapped(h.paneBackground(paneOf(arg))),
		"store" => wrapped(h.store.get(arg)),
		_ => { throw new Error(`haro surface: no value named ${name}`); },
	};
}

function paneOf(text: string): HostPane {
	const pane = JSON.parse<HostPane>(text);
	if (!pane.ok) { throw new Error(`haro surface: a pane did not decode: ${pane.error}`); }
	return pane.value;
}

export function surfaceOf(this v: UserViews): HaroSurface {
	const h = v.surface;
	if (h === null) { throw new Error("internal: a views.ms view reads the window before the window gave its surface"); }
	return h;
}

let serving: UserViews | null = null;
let registered = false;

function served(): HaroSurface {
	const v = serving;
	if (v === null) { throw new Error("internal: a views.ms view reads the window while no views.ms is open"); }
	return v.surfaceOf();
}

function serve(v: UserViews): void {
	const other = serving;
	if (other !== null && other !== v) { throw new Error("internal: two views.ms guests share one process's haro routines"); }
	serving = v;
	registerViewApi();
	if (registered) { return; }
	registered = true;
	implementRoutine("haro.read", (a: RaiserValue[]): RaiserValue =>
		boxString(untrack((): string => read(served(), unboxString(a[0]), unboxString(a[1])))),
		"(string, string) => string");
	implementRoutine("haro.run", (a: RaiserValue[]): RaiserValue => {
		const command = JSON.parse<AppCommand>(unboxString(a[0]));
		if (!command.ok) { throw new Error(`haro surface: a command did not decode: ${command.error}`); }
		served().run(command.value);
		return boxVoid();
	}, "(string) => void");
	implementRoutine("haro.store", (a: RaiserValue[]): RaiserValue => {
		served().store.set(unboxString(a[0]), unboxString(a[1]));
		return boxVoid();
	}, "(string, string) => void");
	implementRoutine("haro.openInbox", (a: RaiserValue[]): RaiserValue =>
		boxInt(openInbox(unboxString(a[0]), servedGeneration())), "(string) => int32");
	implementRoutine("haro.nextCommand", (a: RaiserValue[]): RaiserValue => {
		const promise = hostPromise();
		const waiting = awaitCommand(unboxInt(a[0]) as int32, (command: string): void => {
			resolveHostPromise(promise, hostString(command));
		});
		if (!waiting.ok) { rejectHostPromise(promise, waiting.error); }
		return hostPromiseValue(promise);
	}, "(int32) => Promise<string>");
	implementRoutine("haro.closeInbox", (a: RaiserValue[]): RaiserValue => {
		closeInbox(unboxInt(a[0]) as int32);
		return boxVoid();
	}, "(int32) => void");
}

function servedGeneration(): int32 {
	const v = serving;
	if (v === null) { throw new Error("internal: a views.ms view opens its command inbox while no views.ms is open"); }
	return v.program().generation;
}

export function deliver(this v: UserViews, view: string, command: string): Result<void, string> {
	const runner = v.runner;
	if (runner === null || !v.names().includes(view)) {
		return Result.err(`${view}.${command}: views.ms gives no ${view} view`);
	}
	if (!deliverCommand(view, command, runner.generation)) {
		return Result.err(`${view}.${command}: the ${view} view is not shown`);
	}
	return Result.ok(null);
}

export function watch(this v: UserViews, h: HaroSurface): void {
	v.surface = h;
	createEffect(
		(): string => {
			return `${wrapped(h.hosts())}|${wrapped(h.theme())}|${wrapped(h.frame())}|` +
				`${wrapped(h.titleBar())}|${h.sidebarCols()}|${h.sidebarShown()}|${wrapped(h.closePrompt())}|${wrapped(h.hostDialog())}|` +
				`${wrapped(h.tabRename())}|${wrapped(h.agentFinder())}|${wrapped(h.resume())}|${wrapped(h.window())}|${wrapped(h.keys())}|${h.metrics.rowHeight()}|${h.metrics.cellWidth()}`;
		},
		(now: string, was: string | null): Cleanup | null => {
			const runner = v.runner;
			if (was !== null && v.loaded && runner !== null) {
				const told = callGuest(runner, "haroChanged", []);
				if (!told.ok) { v.onError(told.error); }
			}
			return null;
		},
	);
}

export function program(this v: UserViews): GuestProgram {
	const runner = v.runner;
	if (runner === null) { throw new Error("internal: a views slot mounts before views.ms loaded"); }
	return runner;
}

export function close(this v: UserViews): void {
	v.setNames([]);
	closeInboxes();
	for (const p of [v.compiler, v.runner]) { if (p !== null) { closeGuest(p); } }
	v.compiler = null;
	v.runner = null;
	v.loaded = false;
	if (serving === v) { serving = null; }
}

// Builds views.ms beside the config and swaps it into the running guest in place, so a mounted view keeps
// its signals; an edit the in-place swap refuses (a changed class layout) reloads fresh. A build that fails
// leaves the last good views running and returns why.
export function reload(this v: UserViews): Result<string[], string> {
	const s = v.sources;
	if (!exists(s.file)) {
		v.close();
		return Result.ok([]);
	}
	if (!exists(`${s.neon}/src/platform/raiser/guest.ms`)) {
		return Result.err(`views.ms needs Neon's sources at ${s.neon}, which this build does not carry`);
	}
	try packagesBeside(s.file, s.api);
	try writeChanged(entryOf(s), guestEntry(s));
	if (v.compiler === null) {
		serve(v);
		v.compiler = try opened(s);
	}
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
			if (!fresh.ok) {
				const restarted = loadSavedGuest(runner, saved.value);
				if (!restarted.ok) { return Result.err(described(restarted.error)); }
			}
		}
	}
	const listed = callGuest(runner, "overridden", []);
	if (!listed.ok) { return Result.err(listed.error); }
	const text = listed.value.text();
	const names = text == "" ? [] : text.split(",");
	v.setNames(names);
	return Result.ok(names);
}

// A load writes the names signal, so one asked for from a component body waits until the body has settled.
export function reloadSettled(this v: UserViews, done: (loaded: Result<string[], string>) => void): void {
	onSettled((): Cleanup | null => {
		done(v.reload());
		return null;
	});
}

// The slot gets a View of its own: a GuestSlot whose markers share a parent with a Show's markers makes the
// guest's after-reload handler throw, and the fresh reload after it stops the process
// (.inbox/neon/2026-11-24-haro-guest-views-need-live-props-and-callback-props.md §Slot under Show).
const ROW_BOX: Style = { flexDirection: "row", alignItems: "center", flexGrow: 1, minWidth: 0 };

export function Overridable(props: {
	views: UserViews | null;
	name: string;
	fallback: () => NeonNode;
	box?: Style;
}): NeonNode {
	if (!VIEW_NAMES.includes(props.name)) { throw new Error(`internal: ${props.name} is not a view views.ms can replace`); }
	const v = props.views;
	if (v === null) { return props.fallback(); }
	const guest: NeonNode = (host: Host, parent: HostNode, before: HostNode | null): void => {
		GuestSlot({ program: v.program(), view: props.name, fallback: props.fallback() })(host, parent, before);
	};
	return <Show when={v.names().includes(props.name)} fallback={props.fallback()}>
		<View style={props.box ?? ROW_BOX}>{guest}</View>
	</Show>;
}
