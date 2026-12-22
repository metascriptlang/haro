import { Config } from "../config/config";
import { PaneId } from "../workspace/tree";
import { Direction } from "../workspace/workspace";
import { TailnetAllow, TailnetChoice } from "./tailnet";

export enum Verb {
	Run,
	Start,
	Status,
	Stop,
	Logs,
	Proxy,
	Focus,
	Resume,
	Agent,
	Version,
	Help,
	Install,
	Hold,
	Restart,
}

export struct Invocation {
	verb: Verb;
	listenTailnet: boolean;
	tailnetPort: int32 | null;
	allow: TailnetAllow;
	stateDir: string | null;
	detach: boolean;
	direction: Direction | null;
	pane: PaneId | null;
	carried: string | null;
	haroDir: string | null;
	agent: string | null;
	session: string;
	agentArgs: string;
	hook: boolean;
	command: string[] | null;
	socket: string | null;
}

export const USAGE: string = `usage: haro-server <command> [options]

commands:
  run      serve in the foreground, logging to stderr
  start    serve in the background, logging to the state directory; refused while a server answers
  status   the server's pid, listeners and attached clients
  stop     ask the server to close its shells and exit
  restart  ask the server to hand its programs over and exit, then start this one, which takes them over
  logs     print the log of a server started with start
  proxy    bridge stdin and stdout to the server, starting it when none answers (the window runs this over ssh)
  focus    focus the pane left, right, up or down of a pane: focus <direction> [--pane ID], the pane given by HARO_PANE_ID,
           which the server sets in every shell it starts (an editor runs this when its own window is at that edge)
  resume   record the command that opens a pane's program again, so a restarted server types it there:
           resume [--pane ID] -- COMMAND [ARGUMENT...]; resume clear [--pane ID] forgets it
  agent    record the resume command of the coding agent running in a pane, by the script assets/agents holds for it:
           agent <name> [SESSION_ID] [--args FLAGS] [--pane ID]; an agent's session hooks run
           "$HARO_SERVER_BIN" agent <name> --hook, which reads their JSON on stdin and does nothing outside a Haro pane
  version  this binary's version, protocol version and libghostty-vt build
  install  install the server from <carried-directory> into <haro-directory>; prints the canonical executable path
  hold     keep the server's terminals running while it restarts: hold --socket PATH, the holder's own socket

options:
  --listen-tailnet[=PORT]      also listen on this machine's tailnet addresses (port 7681 unless given)
  --tailnet-allow-identified   let in every identified tailnet user and tagged device, not only the machine's owner
  --state-dir DIR              where start writes and logs reads the log

HARO_SOCKET names the unix socket; the config file is read as the window reads it.`;

const VERBS: string[] = [
	"run",
	"start",
	"status",
	"stop",
	"logs",
	"proxy",
	"focus",
	"resume",
	"agent",
	"version",
	"help",
	"install",
	"hold",
	"restart",
];

const LISTEN_TAILNET = "--listen-tailnet";
const ALLOW_IDENTIFIED = "--tailnet-allow-identified";
const STATE_DIR = "--state-dir";
const PANE = "--pane";
const ARGS = "--args";
export const HOOK = "--hook";
const COMMAND = "--";
const DETACH = "--detach";
const SOCKET = "--socket";
const MAX_PORT: int32 = 65535;

function verbOf(word: string): Verb | null {
	return match (word) {
		"run" => Verb.Run,
		"start" => Verb.Start,
		"status" => Verb.Status,
		"stop" => Verb.Stop,
		"restart" => Verb.Restart,
		"logs" => Verb.Logs,
		"proxy" => Verb.Proxy,
		"focus" => Verb.Focus,
		"resume" => Verb.Resume,
		"agent" => Verb.Agent,
		"version" => Verb.Version,
		"--version" => Verb.Version,
		"help" => Verb.Help,
		"--help" => Verb.Help,
		"-h" => Verb.Help,
		"install" => Verb.Install,
		"hold" => Verb.Hold,
		_ => null,
	};
}

function portOf(text: string): Result<int32, string> {
	const port = parseInt(text);
	if (`${port}` != text || port < 1 || port > MAX_PORT) {
		return Result.err(
			`${LISTEN_TAILNET}=${text}: the port must be 1 to ${MAX_PORT}`,
		);
	}
	return Result.ok(port as int32);
}

function directionOf(word: string): Result<Direction, string> {
	return match (word) {
		"left" => Result.ok(Direction.Left),
		"right" => Result.ok(Direction.Right),
		"up" => Result.ok(Direction.Up),
		"down" => Result.ok(Direction.Down),
		_ => Result.err(`focus ${word}: the direction is left, right, up or down`),
	};
}

export function paneIdOf(text: string): Result<PaneId, string> {
	const id = parseInt(text);
	if (`${id}` != text || id < 1 || id > 2147483647) {
		return Result.err(`pane id ${text}: a pane id is a whole number from 1`);
	}
	return Result.ok((id as int32) as PaneId);
}

function takesTailnet(verb: Verb): boolean {
	return verb == Verb.Run || verb == Verb.Start;
}

function takesPane(verb: Verb): boolean {
	return verb == Verb.Focus || verb == Verb.Agent || verb == Verb.Resume;
}

function takesStateDir(verb: Verb): boolean {
	return verb == Verb.Start || verb == Verb.Logs || verb == Verb.Proxy ||
		verb == Verb.Restart;
}

function named(option: string, arg: string): boolean {
	return arg == option || arg.startsWith(`${option}=`);
}

interface Words {
	command: string;
	args: string[];
	at: int32;
}

function next(this w: Words, missing: string): Result<string, string> {
	if (w.at >= w.args.length) { return Result.err(missing); }
	const word = w.args[w.at];
	w.at += 1;
	return Result.ok(word);
}

function belongs(
	this w: Words,
	option: string,
	commands: string,
): Result<void, string> {
	return Result.err(`${option} belongs to ${commands}, not ${w.command}`);
}

// Whether the command still takes a word of its own, such as a direction.
function positional(
	this ref got: Invocation,
	word: string,
): Result<boolean, string> {
	if (got.verb == Verb.Focus && got.direction === null) {
		got.direction = try directionOf(word);
		return Result.ok(true);
	}
	if (got.verb == Verb.Install && got.carried === null) {
		got.carried = word;
		return Result.ok(true);
	}
	if (got.verb == Verb.Install && got.haroDir === null) {
		got.haroDir = word;
		return Result.ok(true);
	}
	if (got.verb == Verb.Agent && got.agent === null) {
		got.agent = word;
		return Result.ok(true);
	}
	if (got.verb == Verb.Resume && got.command === null && word == "clear") {
		got.command = [];
		return Result.ok(true);
	}
	if (got.verb == Verb.Agent && got.session == "") {
		got.session = word;
		return Result.ok(true);
	}
	return Result.ok(false);
}

function option(
	this ref got: Invocation,
	arg: string,
	words: Words,
): Result<void, string> {
	const verb = got.verb;
	if (named(LISTEN_TAILNET, arg)) {
		if (!takesTailnet(verb)) { return words.belongs(arg, "run or start"); }
		got.listenTailnet = true;
		if (arg != LISTEN_TAILNET) {
			got.tailnetPort = try portOf(arg.slice(LISTEN_TAILNET.length + 1));
		}
		return Result.ok(null);
	}
	if (arg == ALLOW_IDENTIFIED) {
		if (!takesTailnet(verb)) { return words.belongs(arg, "run or start"); }
		got.allow = TailnetAllow.Identified;
		return Result.ok(null);
	}
	if (arg == COMMAND && verb == Verb.Resume && got.command === null) {
		const command = words.args.slice(words.at);
		if (command.length == 0) { return Result.err(`${COMMAND} needs a command`); }
		words.at = words.args.length as int32;
		got.command = command;
		return Result.ok(null);
	}
	if (arg == HOOK && verb == Verb.Agent) {
		got.hook = true;
		return Result.ok(null);
	}
	if (arg == ARGS) {
		if (verb != Verb.Agent) { return words.belongs(ARGS, "agent"); }
		got.agentArgs = try words.next(`${ARGS} needs the agent's flags`);
		return Result.ok(null);
	}
	if (arg == PANE) {
		if (!takesPane(verb)) { return words.belongs(PANE, "focus, resume or agent"); }
		got.pane = try paneIdOf(try words.next(`${PANE} needs a pane id`));
		return Result.ok(null);
	}
	if (arg == SOCKET) {
		if (verb != Verb.Hold) { return words.belongs(SOCKET, "hold"); }
		const missing = `${SOCKET} needs a path`;
		const socket = try words.next(missing);
		if (socket == "") { return Result.err(missing); }
		got.socket = socket;
		return Result.ok(null);
	}
	if (arg == DETACH && verb == Verb.Run) {
		got.detach = true;
		return Result.ok(null);
	}
	if (named(STATE_DIR, arg)) {
		if (!takesStateDir(verb)) {
			return words.belongs(STATE_DIR, "start, logs, proxy or restart");
		}
		const missing = `${STATE_DIR} needs a directory`;
		const dir = arg == STATE_DIR
			? try words.next(missing)
			: arg.slice(STATE_DIR.length + 1);
		if (dir == "") { return Result.err(missing); }
		got.stateDir = dir;
		return Result.ok(null);
	}
	return Result.err(`unknown option ${arg} for ${words.command}`);
}

function lacks(this got: Invocation): string | null {
	return match (got.verb) {
		Verb.Focus => got.direction === null
			? "focus needs a direction: left, right, up or down"
			: null,
		Verb.Install => {
			const carried = got.carried ?? "";
			const haroDir = got.haroDir ?? "";
			carried == ""
				? "install needs a carried-directory and a haro-directory"
				: haroDir == "" ? "install needs a haro-directory" : null
		},
		Verb.Agent => got.agent === null
			? "agent needs the agent's name"
			: null,
		Verb.Resume => got.command === null
			? `resume needs ${COMMAND} and a command, or clear`
			: null,
		Verb.Hold => got.socket === null ? `hold needs ${SOCKET} PATH` : null,
		_ => null,
	};
}

export function parseArgs(args: string[]): Result<Invocation, string> {
	const commands = `one of ${VERBS.join(", ")}`;
	if (args.length == 0) { return Result.err(`no command: ${commands}`); }
	const verb = verbOf(args[0]);
	if (verb === null) {
		return Result.err(`unknown command ${args[0]}: ${commands}`);
	}
	let got: Invocation = {
		verb: verb,
		listenTailnet: false,
		tailnetPort: null,
		allow: TailnetAllow.Owner,
		stateDir: null,
		detach: false,
		direction: null,
		pane: null,
		carried: null,
		haroDir: null,
		agent: null,
		session: "",
		agentArgs: "",
		hook: false,
		command: null,
		socket: null,
	};
	const words: Words = { command: args[0], args: args, at: 1 };
	while (words.at < args.length) {
		const arg = args[words.at];
		words.at += 1;
		if (!arg.startsWith("-") && try got.positional(arg)) { continue; }
		try got.option(arg, words);
	}
	const missing = got.lacks();
	return missing === null ? Result.ok(got) : Result.err(missing);
}

export function runArgs(inv: Invocation): string[] {
	const out = ["run", DETACH];
	if (inv.listenTailnet) {
		const port = inv.tailnetPort;
		out.push(port === null ? LISTEN_TAILNET : `${LISTEN_TAILNET}=${port}`);
	}
	if (inv.allow == TailnetAllow.Identified) { out.push(ALLOW_IDENTIFIED); }
	return out;
}

export function tailnetChoice(
	inv: Invocation,
	config: Config,
): TailnetChoice | null {
	if (!inv.listenTailnet && !config.serverTailnet) {
		return null;
	}
	return {
		port: inv.tailnetPort ?? config.serverTailnetPort,
		allow: inv.allow,
	};
}
