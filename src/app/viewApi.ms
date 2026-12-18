import { cwd, env } from "std/process";
import { ensureDir, exists, fileSize, readFile, remove, removeAll, rename, writeFile } from "std/fs";
import { dirname } from "std/fs/path";
import { FsWatch, closeWatch, nextChanges, watch } from "std/fs/watch";
import { homeDir } from "std/os";
import { configPath } from "../config/source";
import { HostCall,
	HostPromise, RaiserHostValue, RaiserValue, boxString, boxVoid, hostPromise, hostPromiseValue, hostString, implementRoutine, rejectHostPromise,
	resolveHostPromise, unboxString,
} from "msc/embed/index";
import { runPolled } from "../process/polled";
import { SurfaceValue } from "../surface/contract";
import { resumableAgents } from "../server/agents";
import { commandCatalog, parseDo } from "../command/cli";

export const EXEC_TIMEOUT_MS: int32 = 30000;
export const EXEC_TIMEOUT_CAP_MS: int32 = 600000;
const EXEC_OUTPUT_BYTES: int32 = 8 * 1024 * 1024;
const ENV_TIMEOUT_MS: int32 = 10000;
const ENV_BYTES: int32 = 1024 * 1024;
export const TEXT_FILE_BYTES: int32 = 1024 * 1024;

export struct ParsedCommand {
	error: string;
	command: string;
}

export function parsedCommand(words: string[]): ParsedCommand {
	const parsed = parseDo(words);
	return parsed.ok ? { error: "", command: JSON.stringify(parsed.value) } : { error: parsed.error, command: "" };
}

export struct ExecRequest {
	command: string;
	args: string[];
	cwd: string;
	timeout: int32;
}

export struct ExecResult {
	code: int64;
	stdout: string;
	stderr: string;
}

let captured: Map<string, string> | null = null;

async function userEnvironment(): Promise<Result<Map<string, string>, string>> {
	const known = captured;
	if (known !== null) { return Result.ok(known); }
	const shell = env.get("SHELL") != "" ? env.get("SHELL") : "/bin/sh";
	const ran = await runPolled(shell, ["-l", "-i", "-c", "env -0"], {}, ENV_TIMEOUT_MS, ENV_BYTES);
	if (ran.error != "" || ran.code != 0) {
		return Result.err(`the login environment from ${shell} could not be read: ${ran.error != "" ? ran.error : ran.stderr.trim()}`);
	}
	const variables = new Map<string, string>();
	for (const pair of ran.stdout.split("\u{0}")) {
		const at = pair.indexOf("=");
		if (at > 0) { variables.set(pair.slice(0, at), pair.slice(at + 1)); }
	}
	captured = variables;
	return Result.ok(variables);
}

function located(command: string, variables: Map<string, string>): Result<string, string> {
	if (command.includes("/")) { return Result.ok(command); }
	const path = variables.get("PATH") ?? "";
	for (const dir of path.split(":")) {
		if (dir != "" && exists(`${dir}/${command}`)) { return Result.ok(`${dir}/${command}`); }
	}
	return Result.err(`${command} is not on the login PATH (${path})`);
}

export async function execFor(request: ExecRequest): Promise<Result<ExecResult, string>> {
	if (request.timeout < 0) { return Result.err(`exec timeout ${request.timeout} ms is negative`); }
	const timeout = request.timeout == 0 ? EXEC_TIMEOUT_MS : Math.min(request.timeout, EXEC_TIMEOUT_CAP_MS);
	const variables = try await userEnvironment();
	const program = try located(request.command, variables);
	const environment: Record<string, string> = {};
	for (const [key, value] of variables) { environment[key] = value; }
	const ran = await runPolled(program, request.args,
		{ cwd: request.cwd == "" ? undefined : request.cwd, env: environment }, timeout as int32, EXEC_OUTPUT_BYTES);
	if (ran.error != "") { return Result.err(ran.error); }
	return Result.ok({ code: ran.code, stdout: ran.stdout, stderr: ran.stderr });
}

export struct KnownAgent {
	agent: string;
	run: string[];
	installed: boolean;
}

export async function knownAgentsFor(): Promise<Result<KnownAgent[], string>> {
	const variables = try await userEnvironment();
	return Result.ok(resumableAgents().map((agent: string): KnownAgent =>
		({ agent: agent, run: [agent], installed: located(agent, variables).ok })));
}

async function settleKnown(promise: HostPromise): Promise<void> {
	const known = await knownAgentsFor();
	if (known.ok) { resolveHostPromise(promise, answer(known.value)); } else { rejectHostPromise(promise, known.error); }
}

async function settle(request: ExecRequest, promise: HostPromise): Promise<void> {
	const result = await execFor(request);
	if (result.ok) {
		resolveHostPromise(promise, answer(result.value));
	} else {
		rejectHostPromise(promise, result.error);
	}
}

export function readTextFor(path: string): Result<string | null, string> {
	if (!exists(path)) { return Result.ok(null); }
	if (fileSize(path) > TEXT_FILE_BYTES) { return Result.err(`${path} is larger than ${TEXT_FILE_BYTES} bytes`); }
	const read = readFile(path);
	if (!read.ok) { return Result.err(`${path} could not be read: ${read.error.toString()}`); }
	return Result.ok(read.value);
}

export struct WriteRequest {
	path: string;
	text: string;
	expected: string | null;
}

export function writeTextFor(request: WriteRequest): Result<void, string> {
	const path = request.path;
	const current = try readTextFor(path);
	if (request.expected === null && current !== null) {
		return Result.err(`${path} already exists; read it and pass what you read as expected`);
	}
	if (request.expected !== null && current !== request.expected) {
		return Result.err(`${path} changed since it was read; read it again before writing`);
	}
	const fresh = `${path}.haro-new`;
	const wrote = writeFile(fresh, request.text);
	if (!wrote.ok) { return Result.err(`${fresh} could not be written: ${wrote.error.toString()}`); }
	const moved = rename(fresh, path);
	if (!moved.ok) {
		const _gone = remove(fresh);
		return Result.err(`${path} could not be replaced: ${moved.error.toString()}`);
	}
	return Result.ok(null);
}

function answerNow<T>(call: HostCall, value: T): RaiserValue {
	const w: SurfaceValue<T> = { value: value };
	return boxString(call, JSON.stringify(w));
}

function answer<T>(value: T): RaiserHostValue {
	const w: SurfaceValue<T> = { value: value };
	return hostString(JSON.stringify(w));
}

function parkedVoidAnswer(wrote: Result<void, string>): Result<boolean, string> {
	return wrote.ok ? Result.ok(true) : Result.err(wrote.error);
}

function settled<T>(call: HostCall, result: Result<T, string>): RaiserValue {
	const promise = hostPromise(call);
	if (result.ok) {
		resolveHostPromise(promise, answer(result.value));
	} else {
		rejectHostPromise(promise, result.error);
	}
	return hostPromiseValue(promise);
}

export const WATCHED_FOLDERS: int32 = 64;

class Watched {
	watch: FsWatch;
	waiting: HostPromise[] = [];
	pumping: boolean = false;

	constructor(watch: FsWatch) { this.watch = watch; }
}

const watched = new Map<string, Watched>();

function answered(waiting: HostPromise[], paths: string[]): void {
	for (const promise of waiting) { resolveHostPromise(promise, answer(paths)); }
}

async function pumpWatch(path: string, w: Watched): Promise<void> {
	w.pumping = true;
	while (w.waiting.length > 0 && watched.get(path) === w) {
		const changes = await nextChanges(w.watch);
		if (watched.get(path) !== w) { break; }
		const waiting = w.waiting;
		w.waiting = [];
		if (changes.ended) {
			watched.delete(path);
			answered(waiting, []);
			break;
		}
		answered(waiting, changes.rescan ? [path]
			: changes.paths.map((p: string): string => p.startsWith("/") ? p : `${path}/${p}`));
	}
	w.pumping = false;
}

export function watchFolderFor(path: string, promise: HostPromise): void {
	let w = watched.get(path) ?? null;
	if (w === null) {
		if (watched.size >= WATCHED_FOLDERS) {
			rejectHostPromise(promise, `${WATCHED_FOLDERS} folders are watched already; unwatch one before watching ${path}`);
			return;
		}
		const opened = watch(path, true);
		if (!opened.ok) {
			rejectHostPromise(promise, `${path} cannot be watched: ${opened.error.toString()}`);
			return;
		}
		w = new Watched(opened.value);
		watched.set(path, w);
	}
	w.waiting.push(promise);
	if (!w.pumping) { const _pumping = pumpWatch(path, w); }
}

export function unwatchFolder(path: string): void {
	const w = watched.get(path) ?? null;
	if (w === null) { return; }
	watched.delete(path);
	closeWatch(w.watch);
	answered(w.waiting, []);
	w.waiting = [];
}

class Inbox {
	view: string;
	generation: int32;
	queued: string[] = [];
	waiting: ((command: string) => void)[] = [];

	constructor(view: string, generation: int32) {
		this.view = view;
		this.generation = generation;
	}
}

const inboxes = new Map<int32, Inbox>();
let lastInbox: int32 = 0;

function pruneInboxes(generation: int32): void {
	const stale: int32[] = [];
	for (const [id, box] of inboxes) {
		if (box.generation != generation) { stale.push(id); }
	}
	for (const id of stale) { inboxes.delete(id); }
}

export function openInbox(view: string, generation: int32): int32 {
	pruneInboxes(generation);
	lastInbox += 1;
	inboxes.set(lastInbox, new Inbox(view, generation));
	return lastInbox;
}

export function closeInbox(id: int32): void {
	inboxes.delete(id);
}

export function closeInboxes(): void {
	inboxes.clear();
}

export function awaitCommand(id: int32, settle: (command: string) => void): Result<void, string> {
	const box = inboxes.get(id) ?? null;
	if (box === null) { return Result.err(`nextCommand: inbox ${id} is closed; its view is no longer mounted`); }
	if (box.queued.length > 0) {
		settle(box.queued.shift());
	} else {
		box.waiting.push(settle);
	}
	return Result.ok(null);
}

export function deliverCommand(view: string, command: string, generation: int32): boolean {
	pruneInboxes(generation);
	let reached = false;
	for (const box of inboxes.values()) {
		if (box.view != view) { continue; }
		reached = true;
		if (box.waiting.length > 0) {
			box.waiting.shift()(command);
		} else {
			box.queued.push(command);
		}
	}
	return reached;
}

export interface ViewDesktop {
	showTitle: (title: string) => void;
	restoreTitle: () => void;
	showBadge: (count: int32) => void;
	restoreBadge: () => void;
	playSound: (path: string) => Result<void, string>;
}

let desktop: ViewDesktop | null = null;
let titleHeld: string | null = null;
let badgeHeld: int32 | null = null;

export function useDesktop(d: ViewDesktop | null): void {
	desktop = d;
	titleHeld = null;
	badgeHeld = null;
}

export function viewHoldsTitle(): boolean { return titleHeld !== null; }

export function viewHoldsBadge(): boolean { return badgeHeld !== null; }

export function setViewTitle(title: string | null): Result<void, string> {
	const d = desktop;
	if (d === null) { return Result.err("setWindowTitle: no window is open to title"); }
	titleHeld = title;
	if (title === null) { d.restoreTitle(); } else { d.showTitle(title); }
	return Result.ok(null);
}

export function setViewBadge(text: string | null): Result<void, string> {
	const d = desktop;
	if (d === null) { return Result.err("setBadge: no window is open to badge"); }
	if (text === null || text == "") {
		badgeHeld = null;
		d.restoreBadge();
		return Result.ok(null);
	}
	const count = text.parseInt();
	if (`${count}` != text || count < 0 || count > 2147483647) {
		return Result.err(`setBadge: the Dock badge shows a count, and "${text}" is not one`);
	}
	badgeHeld = count as int32;
	d.showBadge(count as int32);
	return Result.ok(null);
}

export function playViewSound(sound: string): Result<void, string> {
	const d = desktop;
	if (d === null) { return Result.err("playSound: no window is open to play from"); }
	if (sound == "") { return Result.err("playSound: name a sound file"); }
	const path = sound.startsWith("/") ? sound : `${dirname(configPath())}/${sound}`;
	if (!exists(path)) { return Result.err(`playSound: ${path} does not exist`); }
	return d.playSound(path);
}

struct Held {
	value: string | null;
}

function heldText(text: string, what: string): string | null {
	const held = JSON.parse<Held>(text);
	if (!held.ok) { throw new Error(`haro ${what}: a request did not decode: ${held.error}`); }
	return held.value.value;
}

function refusal(call: HostCall, result: Result<void, string>): RaiserValue {
	return boxString(call, result.ok ? "" : result.error);
}

let registered = false;

export function registerViewApi(): void {
	if (registered) { return; }
	registered = true;
	implementRoutine("haro.exec", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const promise = hostPromise(call);
		const request = JSON.parse<ExecRequest>(unboxString(call, a[0]));
		if (!request.ok) {
			rejectHostPromise(promise, `haro exec: a request did not decode: ${request.error}`);
		} else {
			const _settling = settle(request.value, promise);
		}
		return hostPromiseValue(promise);
	}, "(string) => Promise<string>");
	implementRoutine("haro.readText", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		settled(call, readTextFor(unboxString(call, a[0]))), "(string) => Promise<string>");
	implementRoutine("haro.writeText", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const request = JSON.parse<WriteRequest>(unboxString(call, a[0]));
		if (!request.ok) { return settled<boolean>(call, Result.err(`haro writeTextFile: a request did not decode: ${request.error}`)); }
		return settled<boolean>(call, parkedVoidAnswer(writeTextFor(request.value)));
	}, "(string) => Promise<string>");
	implementRoutine("haro.watchFolder", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const promise = hostPromise(call);
		watchFolderFor(unboxString(call, a[0]), promise);
		return hostPromiseValue(promise);
	}, "(string) => Promise<string>");
	implementRoutine("haro.unwatchFolder", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		unwatchFolder(unboxString(call, a[0]));
		return boxVoid();
	}, "(string) => void");
	implementRoutine("haro.setWindowTitle", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		refusal(call, setViewTitle(heldText(unboxString(call, a[0]), "setWindowTitle"))), "(string) => string");
	implementRoutine("haro.setBadge", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		refusal(call, setViewBadge(heldText(unboxString(call, a[0]), "setBadge"))), "(string) => string");
	implementRoutine("haro.playSound", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		refusal(call, playViewSound(unboxString(call, a[0]))), "(string) => string");
	implementRoutine("haro.knownAgents", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const promise = hostPromise(call);
		const _settling = settleKnown(promise);
		return hostPromiseValue(promise);
	}, "() => Promise<string>");
	implementRoutine("haro.commands", (call: HostCall, a: RaiserValue[]): RaiserValue =>
		answerNow(call, commandCatalog()), "() => string");
	implementRoutine("haro.parseCommand", (call: HostCall, a: RaiserValue[]): RaiserValue => {
		const words = JSON.parse<SurfaceValue<string[]>>(unboxString(call, a[0]));
		return answerNow(call, words.ok ? parsedCommand(words.value.value) : { error: `a command did not decode: ${words.error}`, command: "" });
	}, "(string) => string");
	implementRoutine("haro.home", (call: HostCall, a: RaiserValue[]): RaiserValue => boxString(call, homeDir()), "() => string");
	implementRoutine("haro.appHome", (call: HostCall, a: RaiserValue[]): RaiserValue => boxString(call, dirname(configPath())), "() => string");
}

test "exec runs a program on the login PATH in a folder and returns its streams and code" {
	const ran = await execFor({ command: "sh", args: ["-c", "pwd; echo err 1>&2; exit 4"], cwd: "/", timeout: 0 });
	assert ran.ok && ran.value.stdout == "/\n" && ran.value.stderr == "err\n" && ran.value.code == 4,
		ran.ok ? `${ran.value.stdout}|${ran.value.stderr}|${ran.value.code}` : ran.error;
}

test "exec refuses a program it cannot find, a negative timeout, and caps a long one" {
	const missing = await execFor({ command: "no-such-haro-program", args: [], cwd: "", timeout: 0 });
	assert !missing.ok && missing.error.includes("not on the login PATH"), missing.ok ? "ran" : missing.error;
	const negative = await execFor({ command: "sh", args: [], cwd: "", timeout: -1 });
	assert !negative.ok && negative.error.includes("negative"), negative.ok ? "ran" : negative.error;
	const slow = await execFor({ command: "sh", args: ["-c", "sleep 5"], cwd: "", timeout: 50 });
	assert !slow.ok && slow.error.includes("did not end within 50 ms"), slow.ok ? "ran" : slow.error;
}

test "a text file reads as null when absent, writes only over what was read, and refuses a stale or blind write" {
	const dir = `${cwd()}/out/viewApi/files`;
	const _clean = removeAll(dir);
	assert ensureDir(dir).ok;
	const path = `${dir}/note.txt`;
	const absent = readTextFor(path);
	assert absent.ok && absent.value === null;
	assert writeTextFor({ path: path, text: "first", expected: null }).ok;
	const blind = writeTextFor({ path: path, text: "again", expected: null });
	assert !blind.ok && blind.error.includes("already exists"), blind.ok ? "wrote" : blind.error;
	const stale = writeTextFor({ path: path, text: "second", expected: "something else" });
	assert !stale.ok && stale.error.includes("changed since it was read"), stale.ok ? "wrote" : stale.error;
	assert writeTextFor({ path: path, text: "second", expected: "first" }).ok;
	const read = readTextFor(path);
	assert read.ok && read.value == "second" && !exists(`${path}.haro-new`);
}

test "a view holds the window title and the Dock badge until it gives them back, and a badge is a count" {
	const shown: string[] = [];
	assert !setViewTitle("x").ok;
	useDesktop({
		showTitle: (title: string): void => { shown.push(`title ${title}`); },
		restoreTitle: (): void => { shown.push("title restored"); },
		showBadge: (count: int32): void => { shown.push(`badge ${count}`); },
		restoreBadge: (): void => { shown.push("badge restored"); },
		playSound: (path: string): Result<void, string> => { shown.push(`sound ${path}`); return Result.ok(null); },
	});
	assert setViewTitle("agents 3").ok && viewHoldsTitle();
	assert setViewTitle(null).ok && !viewHoldsTitle();
	assert setViewBadge("4").ok && viewHoldsBadge();
	const word = setViewBadge("four");
	assert !word.ok && word.error.includes("not one"), word.ok ? "shown" : word.error;
	assert setViewBadge(null).ok && !viewHoldsBadge();
	const missing = playViewSound("/no/such/haro/sound.mp3");
	assert !missing.ok && missing.error.includes("does not exist"), missing.ok ? "played" : missing.error;
	assert shown.join("|") == "title agents 3|title restored|badge 4|badge restored", shown.join("|");
	useDesktop(null);
}

test "known agents are the ones Haro resumes, each saying whether the login PATH has it" {
	const known = await knownAgentsFor();
	assert known.ok, known.ok ? "" : known.error;
	assert known.value.map((k: KnownAgent): string => k.agent).join(",") == resumableAgents().join(","),
		known.value.map((k: KnownAgent): string => k.agent).join(",");
	assert known.value.every((k: KnownAgent): boolean => k.run.length == 1 && k.run[0] == k.agent);
}

test "a view command waits in each mounted inbox of its view until the view asks, in order" {
	const heard: string[] = [];
	const a = openInbox("sidebar", 1);
	const b = openInbox("sidebar", 1);
	const other = openInbox("statusBar", 1);
	assert deliverCommand("sidebar", "first", 1) && deliverCommand("sidebar", "second", 1);
	assert awaitCommand(a, (c: string): void => { heard.push(`a ${c}`); }).ok;
	assert awaitCommand(b, (c: string): void => { heard.push(`b ${c}`); }).ok;
	assert awaitCommand(a, (c: string): void => { heard.push(`a ${c}`); }).ok;
	assert awaitCommand(other, (c: string): void => { heard.push(`other ${c}`); }).ok;
	assert heard.join("|") == "a first|b first|a second", heard.join("|");
	assert deliverCommand("statusBar", "toggle", 1);
	assert heard.join("|") == "a first|b first|a second|other toggle", heard.join("|");
	closeInbox(a);
	closeInbox(b);
	closeInbox(other);
}

test "a closed inbox or an older program's inbox gets no command, and a view with none is not reached" {
	const heard: string[] = [];
	const old = openInbox("brand", 1);
	assert awaitCommand(old, (c: string): void => { heard.push(`old ${c}`); }).ok;
	const shown = openInbox("brand", 2);
	assert awaitCommand(shown, (c: string): void => { heard.push(`shown ${c}`); }).ok;
	assert deliverCommand("brand", "spin", 2);
	assert heard.join("|") == "shown spin", heard.join("|");
	const gone = awaitCommand(old, (c: string): void => {});
	assert !gone.ok && gone.error.includes("closed"), gone.ok ? "waits" : gone.error;
	closeInbox(shown);
	assert !deliverCommand("brand", "spin", 2);
	assert !deliverCommand("topBar", "spin", 2);
}
