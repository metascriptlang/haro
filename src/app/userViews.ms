import { exists, readFile, rename, remove, writeFile } from "std/fs";
import { dirname } from "std/fs/path";
import { parseSource } from "msc/parser/statements/validation";
import { createDefineTable } from "msc/compiler/defines";
import { getDeclName } from "msc/checker/collectPass";
import { NodeKind, ProgramData } from "msc/ast/node";
import { HaroLayout, checkLayout } from "../surface/viewLayout";
import { OverlayAt, OverlayRequest, ToastProps } from "../surface/dialog";
import { LinkClick } from "../surface/frame";
import { fileUri, isLocalHost } from "../term/pwd";
import { hostname } from "std/os";
import { NeonNode } from "../../../neon/src/render/node";
import { For } from "../../../neon/src/macros/ui/flow";
import { View } from "../../../neon/src/components/primitives";
import { Style } from "../../../neon/src/render/style";
import { Accessor, Setter, createSignal, untrack } from "../../../neon/src/core/signal";
import { createEffect, onSettled } from "../../../neon/src/core/effect";
import { Cleanup } from "../../../neon/src/core/types";
import {
	Diagnostic,
	GuestProgram,
	GuestSlot,
	callGuest, hostString,
	closeGuest,
	loadSavedGuest,
	openGuest,
	refreshSavedGuest,
	reloadSavedGuest,
	saveGuest,
} from "../../../neon/src/platform/raiser/native";
import { ProjectOverlay, applyProjectConfig } from "msc/compiler/options";
import { System, machineSystem } from "msc/utils/system";
import { IoError } from "std/io/errors";
import { Buffer } from "std/core/buffer";
import { HostCall,
	HostRoutine, RaiserHostFn, RaiserValue, boxInt, boxString, boxVoid, hostPromise, hostPromiseValue, hostString, implementRoutine,
	rejectHostPromise, resolveHostPromise, unboxInt, unboxString,
} from "msc/embed/index";
import { AppCommand, HaroSurface, HostPane, SurfaceMetrics, SurfaceValue } from "../surface/surface";
import { packagesBeside } from "../config/packages";
import { awaitCommand, closeInbox, closeInboxes, deliverCommand, openInbox, viewApiRoutines } from "./viewApi";

export interface ViewSources {
	file: string;
	api: string;
	neon: string;
	metascript: string;
}

function guestEntry(s: ViewSources): Result<string, string> {
	const source = readFile(s.file);
	if (!source.ok) { return Result.err(`cannot read ${s.file}`); }
	const parsed = parseSource(source.value, createDefineTable());
	if (!parsed.ok) { return Result.err(`${s.file}: ${parsed.error}`); }
	const exports = (parsed.value.data as ProgramData).programStmts
		.filter(stmt => stmt.kind == NodeKind.ExportDecl).map(stmt => getDeclName(stmt));
	const hasLayout = exports.includes("layout");
	const handlesLinks = exports.includes("handleLink");
	if (!hasLayout && !exports.includes("views") && !handlesLinks) {
		return Result.err(`${s.file}: export a views registry, layout or handleLink`);
	}
	const guest = JSON.stringify(`${s.neon}/src/platform/raiser/guest`);
	return Result.ok(`import { mountGuest } from ${guest};\n` +
		`import { NeonNode } from ${JSON.stringify(`${s.neon}/src/render/hostTypes`)};\n` +
		`import { onCleanup } from ${JSON.stringify(`${s.neon}/src/core/cleanup`)};\n` +
		`import { HaroViews, HaroLayout, LinkAnswer, LinkClick } from "haro/views";\n` +
		`import { closeInbox, haroSurface, nextCommand, openInbox } from "haro/surface";\n` +
		(exports.includes("views") ? `import { views as written } from "./views";\n` : "") +
		(hasLayout ? `import { layout } from "./views";\n` : "") +
		(handlesLinks ? `import { handleLink } from "./views";\n` : "") +
		`export { raiserDispatch, raiserDispose } from ${guest};\n` +
		`export { haroChanged } from "haro/surface";\n` +
		`const views: HaroViews = ${exports.includes("views") ? "written" : "{}"};\n` +
		`const tree: HaroLayout | null = ${hasLayout ? "layout" : "null"};\n` +
		"export function overridden(): string {\n" +
		"\tconst names: string[] = [];\n" +
		"\tfor (const name of views.keys()) { names.push(name); }\n" +
		`\treturn JSON.stringify({ names: names, layout: tree, links: ${handlesLinks} });\n}\n` +
		"export function linkClicked(click: string): string {\n" +
		(handlesLinks
			? "\tconst decoded = JSON.parse<LinkClick>(click);\n" +
				"\tif (!decoded.ok) { throw new Error(`internal: a link click did not decode: ${decoded.error}`); }\n" +
				"\tconst answer: LinkAnswer = handleLink(decoded.value);\n\treturn answer;\n}\n"
			: "\tthrow new Error(\"internal: views.ms gives no handleLink\");\n}\n") +
		"function mountListening(root: int32, name: string, shown: (next: () => Promise<string>) => NeonNode): void {\n" +
		"\tmountGuest(root, (): NeonNode => {\n" +
		"\t\tconst inbox = openInbox(name);\n" +
		"\t\tonCleanup((): void => { closeInbox(inbox); });\n" +
		"\t\treturn shown((): Promise<string> => nextCommand(inbox));\n" +
		"\t});\n}\n" +
		"export function mountView(root: int32, name: string, input: string): void {\n" +
		"\tconst view = views.get(name);\n" +
		"\tif (view === null) { throw new Error(`views.ms gives no ${name} view`); }\n" +
		"\tmountListening(root, name, (next: () => Promise<string>): NeonNode =>\n" +
		"\t\tview({ haro: haroSurface(), input, nextCommand: next }));\n}\n" +
		"export function mountPopup(root: int32, name: string, input: string, id: string): void {\n" +
		"\tconst view = views.get(name);\n" +
		"\tif (view === null) { throw new Error(`views.ms gives no ${name} popup view`); }\n" +
		"\tmountListening(root, name, (next: () => Promise<string>): NeonNode =>\n" +
		"\t\tview({ haro: haroSurface(), input, popupId: id, nextCommand: next }));\n}\n");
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

struct ViewRegistry {
	names: string[];
	layout: HaroLayout | null;
	links: boolean;
}

function registryOf(p: GuestProgram): Result<ViewRegistry, string> {
	const listed = try callGuest(p, "overridden", []);
	const registry = try JSON.parse<ViewRegistry>(listed.text());
	if (registry.layout !== null) { try checkLayout(registry.layout, registry.names); }
	return Result.ok(registry);
}

function inspectGuest(p: GuestProgram, bytes: Uint8Array): Result<ViewRegistry, string> {
	const loaded = loadSavedGuest(p, bytes);
	if (!loaded.ok) { return Result.err(described(loaded.error)); }
	return registryOf(p);
}

export struct GuestPopupEntry {
	id: string;
	overlay: OverlayRequest;
}

export class UserViews {
	sources: ViewSources;
	compiler: GuestProgram | null = null;
	runner: GuestProgram | null = null;
	loaded: boolean = false;
	layout: Accessor<HaroLayout | null>;
	setLayout: Setter<HaroLayout | null>;
	layoutText: string = "null";
	names: Accessor<string[]>;
	setNames: Setter<string[]>;
	popups: Accessor<GuestPopupEntry[]>;
	setPopups: Setter<GuestPopupEntry[]>;
	nextPopupId: int32 = 0;
	pointer: OverlayAt = { x: 0, y: 0 };
	toasts: Accessor<ToastProps[]>;
	setToasts: Setter<ToastProps[]>;
	nextToastId: int32 = 0;
	stockNotify: (title: string, body: string) => void =
		(title: string, body: string): void => {};
	handlesLinks: boolean = false;
	loadingViews: boolean = false;
	onError: (message: string) => void = (message: string): void => { console.error(message); };
	surface: HaroSurface | null = null;

	constructor(sources: ViewSources) {
		this.sources = sources;
		const [layout, setLayout] = createSignal<HaroLayout | null>(null);
		this.layout = layout;
		this.setLayout = setLayout;
		const [names, setNames] = createSignal<string[]>([]);
		this.names = names;
		this.setNames = setNames;
		const [popups, setPopups] = createSignal<GuestPopupEntry[]>([]);
		this.popups = popups;
		this.setPopups = setPopups;
		const [toasts, setToasts] = createSignal<ToastProps[]>([]);
		this.toasts = toasts;
		this.setToasts = setToasts;
	}
}

// The config's folder is the guest's project and holds its entry, so views.ms and what it imports reload as
// the program's own modules: one outside the entry's folder is a library chunk, which a reload refuses until
// a restart.
// Refresh comes from a host overlay, so the person's build.ms stays as they keep it. Neon's openGuest takes
// no overlay yet (.inbox/neon/2026-11-24-haro-guest-views-need-live-props-and-callback-props.md), so the
// overlay is applied to the interpreter openGuest made, as openGuest applies the project's own config.
function opened(s: ViewSources, system: System | null = null): Result<GuestProgram, string> {
	const project = dirname(s.file);
	const p = try openGuest({ projectRoot: project, runtimeRoot: s.metascript, system });
	for (const r of haroRoutines()) { implementRoutine(p.interp, r.name, r.routine, r.signature); }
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
		"sidebarLeft" => wrapped(h.sidebarLeft()),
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

function overlayOwner(call: string): UserViews {
	const v = serving;
	if (v === null) { throw new Error(`haro ${call}: no views guest is active`); }
	if (v.loadingViews) { throw new Error(`haro ${call}: cannot change overlays while loading views.ms`); }
	return v;
}

function serve(v: UserViews): void {
	const other = serving;
	if (other !== null && other !== v) { throw new Error("internal: two views.ms guests share one process's haro routines"); }
	serving = v;
	if (registered) { return; }
	registered = true;
	for (const r of haroRoutines()) { implementRoutine(r.name, r.routine, r.signature); }
}

function haroRoutines(): HostRoutine[] {
	return [...viewApiRoutines(), ...surfaceRoutines()];
}

function surfaceRoutines(): HostRoutine[] {
	const list: HostRoutine[] = [];
	const add = (name: string, routine: RaiserHostFn, signature: string): void => {
		list.push({ name: name, signature: signature, routine: routine });
	};
	add("haro.read", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		boxString(call, untrack((): string => read(served(), unboxString(call, a[0]), unboxString(call, a[1])))),
		"(string, string) => string");
	add("haro.run", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const command = JSON.parse<AppCommand>(unboxString(call, a[0]));
		if (!command.ok) { throw new Error(`haro surface: a command did not decode: ${command.error}`); }
		served().run(command.value);
		return boxVoid();
	}, "(string) => void");
	add("haro.store", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		served().store.set(unboxString(call, a[0]), unboxString(call, a[1]));
		return boxVoid();
	}, "(string, string) => void");
	add("haro.openInbox", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		boxInt(openInbox(unboxString(call, a[0]), servedGeneration())), "(string) => int32");
	add("haro.nextCommand", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const promise = hostPromise(call);
		const waiting = awaitCommand(unboxInt(a[0]) as int32, (command: string): void => {
			resolveHostPromise(promise, hostString(command));
		});
		if (!waiting.ok) { rejectHostPromise(promise, waiting.error); }
		return hostPromiseValue(promise);
	}, "(int32) => Promise<string>");
	add("haro.closeInbox", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		closeInbox(unboxInt(a[0]) as int32);
		return boxVoid();
	}, "(int32) => void");
	add("haro.overlay.open", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const v = overlayOwner("openOverlay");
		const decoded = JSON.parse<OverlayRequest>(unboxString(call, a[0]));
		if (!decoded.ok) { throw new Error(`internal: an overlay request did not decode: ${decoded.error}`); }
		const asked = decoded.value;
		if (asked.kind != "dialog" && asked.kind != "popup") {
			throw new Error(`haro openOverlay: no overlay kind "${asked.kind}"; use "dialog" or "popup"`);
		}
		if (!untrack((): boolean => v.names().includes(asked.view))) {
			throw new Error(`haro openOverlay: no view named "${asked.view}" is registered`);
		}
		const overlay: OverlayRequest = asked.kind == "popup" && asked.at === null
			? { ...asked, at: v.pointer } : asked;
		const id = `p${v.nextPopupId}`;
		v.nextPopupId = v.nextPopupId + 1;
		v.setPopups((entries: GuestPopupEntry[]): GuestPopupEntry[] => [...entries, { id, overlay }]);
		return boxString(call, id);
	}, "(string) => string");
	add("haro.overlay.close", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		overlayOwner("closeOverlay").dismissPopup(unboxString(call, a[0]));
		return boxVoid();
	}, "(string) => void");
	add("haro.toast.post", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		overlayOwner("notify").notify(unboxString(call, a[0]), unboxString(call, a[1]));
		return boxVoid();
	}, "(string, string) => void");
	add("haro.toast.dismiss", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		overlayOwner("dismissToast").dismissToast(unboxString(call, a[0]));
		return boxVoid();
	}, "(string) => void");
	return list;
}

const MAX_VISIBLE_TOASTS: int32 = 4;

export function notify(this v: UserViews, title: string, body: string): void {
	if (v.runner === null || !untrack((): boolean => v.names().includes("toast"))) {
		v.stockNotify(title, body);
		return;
	}
	const id = `t${v.nextToastId}`;
	v.nextToastId += 1;
	v.setToasts((entries: ToastProps[]): ToastProps[] =>
		[...entries.slice(1 - MAX_VISIBLE_TOASTS), { id, title, body }]);
}

// A click views.ms answers "handled" stops there; "pass" goes to the stock opener, which keeps its own checks.
// A handler that throws or answers anything else stops the click and says why.
export function openLink(this v: UserViews, click: LinkClick, stock: () => void): void {
	const runner = v.runner;
	if (runner === null || !v.handlesLinks) {
		stock();
		return;
	}
	const answered = callGuest(runner, "linkClicked", [hostString(JSON.stringify(click))]);
	if (!answered.ok) {
		v.linkFailed(answered.error);
		return;
	}
	const answer = answered.value.text();
	if (answer == "pass") {
		stock();
	} else if (answer != "handled") {
		v.linkFailed(`answered "${answer}"; handleLink answers "handled" or "pass"`);
	}
}

function linkFailed(this v: UserViews, problem: string): void {
	v.onError(`views.ms handleLink: ${problem}`);
	v.notify("Link not opened", problem);
}

export function linkClickOf(uri: string, at: HostPane): LinkClick {
	const file = fileUri(uri);
	if (!file.ok) { return { uri, kind: "url", path: null, at }; }
	const local = isLocalHost(file.value.host, hostname());
	return { uri, kind: "file", path: local ? file.value.path : null, at };
}

export function dismissToast(this v: UserViews, id: string): void {
	v.setToasts((entries: ToastProps[]): ToastProps[] =>
		entries.filter((e: ToastProps): boolean => e.id !== id));
}

export function dismissPopup(this v: UserViews, id: string): void {
	v.setPopups((entries: GuestPopupEntry[]): GuestPopupEntry[] =>
		entries.filter((e: GuestPopupEntry): boolean => e.id !== id));
}

function servedGeneration(): int32 {
	const v = serving;
	const runner = v !== null ? v.runner : null;
	if (runner === null) { throw new Error("internal: a views.ms view opens its command inbox while no views.ms is open"); }
	return runner.generation;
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
				`${wrapped(h.titleBar())}|${h.sidebarCols()}|${h.sidebarShown()}|${h.sidebarLeft()}|${wrapped(h.closePrompt())}|${wrapped(h.hostDialog())}|` +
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

function programsFor(v: UserViews, name: string): GuestProgram[] {
	const names = v.names();
	const runner = v.runner;
	return runner !== null && names.includes(name) ? [runner] : [];
}

export function close(this v: UserViews): void {
	v.setLayout(null);
	v.layoutText = "null";
	v.setNames([]);
	v.setPopups([]);
	v.setToasts([]);
	v.handlesLinks = false;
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
// Every file a build of views.ms reads, through the same guest a reload opens, so a bundle can carry exactly
// what its views need.
export function viewFiles(s: ViewSources): Result<string[], string> {
	const machine = machineSystem();
	const read: string[] = [];
	const recorded = (path: string, ok: boolean): void => {
		if (ok && !read.includes(path)) { read.push(path); }
	};
	const recording: System = {
		...machine,
		readFile: (path: string): Result<string, IoError> => {
			const got = machine.readFile(path);
			recorded(path, got.ok);
			return got;
		},
		readFileBytes: (path: string): Result<Buffer, IoError> => {
			const got = machine.readFileBytes(path);
			recorded(path, got.ok);
			return got;
		},
	};
	try packagesBeside(s.file, s.api);
	try writeChanged(entryOf(s), try guestEntry(s));
	serve(new UserViews(s));
	const saved = saveGuest(try opened(s, recording), entryOf(s));
	if (!saved.ok) { return Result.err(described(saved.error)); }
	return Result.ok(read);
}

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
	const entry = try guestEntry(s);
	try writeChanged(entryOf(s), entry);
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
	const candidate = v.loaded ? try opened(s) : runner;
	v.loadingViews = true;
	try {
		const registry = try inspectGuest(candidate, saved.value);
		if (v.loaded && !refreshSavedGuest(runner, saved.value).ok) {
			if (v.names().some(name => !registry.names.includes(name))) {
				candidate.onError = runner.onError;
				v.runner = candidate;
				closeGuest(runner);
			} else if (!reloadSavedGuest(runner, saved.value).ok) {
				const restarted = loadSavedGuest(runner, saved.value);
				if (!restarted.ok) { return Result.err(described(restarted.error)); }
			}
		}
		v.loadingViews = false;
		v.loaded = true;
		const text = JSON.stringify(registry.layout);
		if (v.layoutText != text) {
			v.layoutText = text;
			v.setLayout(registry.layout);
		}
		v.setNames(registry.names);
		v.handlesLinks = registry.links;
		if (!registry.names.includes("toast")) { v.setToasts([]); }
		const prevPopups = untrack((): GuestPopupEntry[] => v.popups());
		if (prevPopups.some((e: GuestPopupEntry): boolean => !registry.names.includes(e.overlay.view))) {
			v.setPopups(prevPopups.filter((e: GuestPopupEntry): boolean => registry.names.includes(e.overlay.view)));
		}
		return Result.ok(registry.names);
	} finally {
		v.loadingViews = false;
		if (candidate !== v.runner) { closeGuest(candidate); }
	}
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
	input?: string;
	fallback: () => NeonNode;
	box?: Style;
}): NeonNode {
	const v = props.views;
	if (v === null) { return props.fallback(); }
	return <For each={programsFor(v, props.name)} fallback={props.fallback()}>
		{(program: GuestProgram): NeonNode => <View style={props.box ?? ROW_BOX}>
			{GuestSlot({ program, view: "mountView", args: [hostString(props.name), hostString(props.input ?? "{}")],
				fallback: props.fallback() })}
		</View>}
	</For>;
}

export function PopupSlot(props: {
	views: UserViews | null;
	id: string;
	name: string;
	input: string;
	fallback: () => NeonNode;
}): NeonNode {
	const v = props.views;
	if (v === null) { return props.fallback(); }
	const runner = v.runner;
	if (runner === null) { return props.fallback(); }
	return GuestSlot({ program: runner, view: "mountPopup",
		args: [hostString(props.name), hostString(props.input), hostString(props.id)],
		fallback: props.fallback() });
}
