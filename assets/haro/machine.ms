import { AppCommand, CommandEntry } from "../../src/command/command";

export { CommandEntry } from "../../src/command/command";

export interface ExecResult {
	code: int64;
	stdout: string;
	stderr: string;
}

export interface ExecOptions {
	cwd?: string;
	timeout?: int32;
}

struct Answer<T> {
	value: T;
}

function answered<T>(text: string, what: string): T {
	const read = JSON.parse<Answer<T>>(text);
	if (!read.ok) { throw new Error(`haro ${what}: the result did not decode: ${read.error}`); }
	return read.value.value;
}

struct ExecRequest {
	command: string;
	args: string[];
	cwd: string;
	timeout: int32;
}

extern function hostExec(request: string): Promise<string> from "haro.exec";

export async function exec(command: string, args: string[] = [], options: ExecOptions = {}): Promise<ExecResult> {
	const request: ExecRequest = { command: command, args: args, cwd: options.cwd ?? "", timeout: options.timeout ?? 0 };
	return answered<ExecResult>(await hostExec(JSON.stringify(request)), "exec");
}

extern function hostReadText(path: string): Promise<string> from "haro.readText";
extern function hostWriteText(request: string): Promise<string> from "haro.writeText";
extern function hostHome(): string from "haro.home";
extern function hostAppHome(): string from "haro.appHome";

struct WriteRequest {
	path: string;
	text: string;
	expected: string | null;
}

export function home(): string { return hostHome(); }

export function appHome(): string { return hostAppHome(); }

export async function readTextFile(path: string): Promise<string | null> {
	return answered<string | null>(await hostReadText(path), "readTextFile");
}

export async function writeTextFile(path: string, text: string, expected: string | null): Promise<void> {
	const request: WriteRequest = { path: path, text: text, expected: expected };
	const _written = await hostWriteText(JSON.stringify(request));
}

extern function hostWatchFolder(path: string): Promise<string> from "haro.watchFolder";
extern function hostUnwatchFolder(path: string): void from "haro.unwatchFolder";

export async function watchFolder(path: string): Promise<string[]> {
	return answered<string[]>(await hostWatchFolder(path), "watchFolder");
}

export function unwatchFolder(path: string): void { hostUnwatchFolder(path); }

extern function hostSetWindowTitle(request: string): string from "haro.setWindowTitle";
extern function hostSetBadge(request: string): string from "haro.setBadge";

struct Held {
	value: string | null;
}

function refused(answer: string): void {
	if (answer != "") { throw new Error(answer); }
}

export function setWindowTitle(title: string | null): void {
	const held: Held = { value: title };
	refused(hostSetWindowTitle(JSON.stringify(held)));
}

export function setBadge(text: string | null): void {
	const held: Held = { value: text };
	refused(hostSetBadge(JSON.stringify(held)));
}

extern function hostPlaySound(sound: string): string from "haro.playSound";

export function playSound(sound: string): void { refused(hostPlaySound(sound)); }

export interface PickFolderOptions {
	prompt?: string;
}

extern function hostPickFolder(prompt: string): Promise<string> from "haro.pickFolder";

export async function pickFolder(options: PickFolderOptions = {}): Promise<string | null> {
	return answered<string | null>(await hostPickFolder(options.prompt ?? "Open"), "pickFolder");
}

export interface KnownAgent {
	agent: string;
	run: string[];
	installed: boolean;
}

extern function hostKnownAgents(): Promise<string> from "haro.knownAgents";

export async function knownAgents(): Promise<KnownAgent[]> {
	return answered<KnownAgent[]>(await hostKnownAgents(), "knownAgents");
}

extern function hostFonts(): Promise<string> from "haro.fonts";

export async function fonts(): Promise<string[]> {
	return answered<string[]>(await hostFonts(), "fonts");
}

struct ParsedCommand {
	error: string;
	command: string;
}

extern function hostCommands(): string from "haro.commands";
extern function hostParseCommand(words: string): string from "haro.parseCommand";

export function commands(): CommandEntry[] { return answered<CommandEntry[]>(hostCommands(), "commands"); }

export function command(name: string, args: string[]): AppCommand {
	const words: Answer<string[]> = { value: [name, ...args] };
	const parsed = answered<ParsedCommand>(hostParseCommand(JSON.stringify(words)), "command");
	if (parsed.error != "") { throw new Error(`haro command ${name}: ${parsed.error}`); }
	const read = JSON.parse<AppCommand>(parsed.command);
	if (!read.ok) { throw new Error(`haro command ${name}: the command did not decode: ${read.error}`); }
	return read.value;
}
