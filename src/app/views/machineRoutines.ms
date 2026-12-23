import { dirname } from "std/fs/path";
import { homeDir } from "std/os";
import {
	HostCall,
	HostPromise,
	HostRoutine,
	RaiserHostFn,
	RaiserValue,
	boxString,
	boxVoid,
	hostPromise,
	hostPromiseValue,
	rejectHostPromise,
	unboxString,
} from "msc/embed/index";
import { commandCatalog, parseDo } from "../../command/cli";
import { installedFamilies } from "../../config/fonts";
import { configPath } from "../../config/paths";
import { SurfaceValue } from "../../surface/contract";
import { answerNow, settle, settled } from "./answers";
import {
	pickViewFolder,
	playViewSound,
	setViewBadge,
	setViewTitle,
} from "./desktop";
import { ExecRequest, execFor, knownAgentsFor } from "./exec";
import { unwatchFolder, watchFolder } from "./folderWatch";
import { WriteRequest, readTextFor, writeTextFor } from "./textFiles";

struct ParsedCommand {
	error: string;
	command: string;
}

function parsedCommand(words: string[]): ParsedCommand {
	const parsed = parseDo(words);
	return parsed.ok
		? { error: "", command: JSON.stringify(parsed.value) }
		: { error: parsed.error, command: "" };
}

async function settleExec(
	request: ExecRequest,
	promise: HostPromise,
): Promise<void> {
	settle(promise, await execFor(request));
}

async function settleKnownAgents(promise: HostPromise): Promise<void> {
	settle(promise, await knownAgentsFor());
}

async function settlePickedFolder(
	prompt: string,
	promise: HostPromise,
): Promise<void> {
	settle(promise, await pickViewFolder(prompt));
}

function written(request: WriteRequest): Result<boolean, string> {
	try writeTextFor(request);
	return Result.ok(true);
}

struct Held {
	value: string | null;
}

function heldText(text: string, what: string): string | null {
	const held = JSON.parse<Held>(text);
	if (!held.ok) {
		throw new Error(`haro ${what}: a request did not decode: ${held.error}`);
	}
	return held.value.value;
}

function refusal(call: HostCall, result: Result<void, string>): RaiserValue {
	return boxString(call, result.ok ? "" : result.error);
}

export function machineRoutines(): HostRoutine[] {
	const list: HostRoutine[] = [];
	const add = (
		name: string,
		signature: string,
		routine: RaiserHostFn,
	): void => {
		list.push({ name: name, signature: signature, routine: routine });
	};
	add(
		"haro.exec",
		"(string) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const promise = hostPromise(call);
			const request = JSON.parse<ExecRequest>(unboxString(call, a[0]));
			if (request.ok) {
				const _settling = settleExec(request.value, promise);
			} else {
				rejectHostPromise(
					promise,
					`haro exec: a request did not decode: ${request.error}`,
				);
			}
			return hostPromiseValue(promise);
		},
	);
	add(
		"haro.readText",
		"(string) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			settled(call, readTextFor(unboxString(call, a[0]))),
	);
	add(
		"haro.writeText",
		"(string) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const request = JSON.parse<WriteRequest>(unboxString(call, a[0]));
			if (request.ok) {
				return settled(call, written(request.value));
			}
			return settled<boolean>(
				call,
				Result.err(
					`haro writeTextFile: a request did not decode: ${request.error}`,
				),
			);
		},
	);
	add(
		"haro.watchFolder",
		"(string) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const promise = hostPromise(call);
			watchFolder(unboxString(call, a[0]), promise);
			return hostPromiseValue(promise);
		},
	);
	add(
		"haro.unwatchFolder",
		"(string) => void",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			unwatchFolder(unboxString(call, a[0]));
			return boxVoid();
		},
	);
	add(
		"haro.setWindowTitle",
		"(string) => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const title = heldText(unboxString(call, a[0]), "setWindowTitle");
			return refusal(call, setViewTitle(title));
		},
	);
	add(
		"haro.setBadge",
		"(string) => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const badge = heldText(unboxString(call, a[0]), "setBadge");
			return refusal(call, setViewBadge(badge));
		},
	);
	add(
		"haro.playSound",
		"(string) => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			refusal(call, playViewSound(unboxString(call, a[0]))),
	);
	add(
		"haro.pickFolder",
		"(string) => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const promise = hostPromise(call);
			const _picking = settlePickedFolder(unboxString(call, a[0]), promise);
			return hostPromiseValue(promise);
		},
	);
	add(
		"haro.knownAgents",
		"() => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const promise = hostPromise(call);
			const _settling = settleKnownAgents(promise);
			return hostPromiseValue(promise);
		},
	);
	add(
		"haro.fonts",
		"() => Promise<string>",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			settled(call, installedFamilies()),
	);
	add(
		"haro.commands",
		"() => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			answerNow(call, commandCatalog()),
	);
	add(
		"haro.parseCommand",
		"(string) => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue => {
			const words = JSON.parse<SurfaceValue<string[]>>(unboxString(call, a[0]));
			if (words.ok) {
				return answerNow(call, parsedCommand(words.value.value));
			}
			const refused: ParsedCommand = {
				error: `a command did not decode: ${words.error}`,
				command: "",
			};
			return answerNow(call, refused);
		},
	);
	add(
		"haro.home",
		"() => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			boxString(call, homeDir()),
	);
	add(
		"haro.appHome",
		"() => string",
		(call: HostCall, a: RaiserValue[]): RaiserValue =>
			boxString(call, dirname(configPath())),
	);
	return list;
}
