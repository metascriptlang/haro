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
