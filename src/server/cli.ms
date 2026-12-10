import { homeDir } from "std/os";
import { env } from "std/process";
import { Config, defaults } from "../config/config";
import { TailnetAllow } from "./tailnet";
import { TailnetChoice } from "./serve";
import { Direction } from "../workspace/workspace";
import { PaneId } from "../workspace/tree";
import { dirname } from "std/fs/path";
import { defaultSocketPath } from "./transport";

// What a server keeps in the state directory is named after its socket; a socket outside the default
// directory adds a hash of its directory, so a server on another HARO_SOCKET never reads, overwrites
// or locks the person's own.
export function instanceName(socket: string, defaultSocket: string): string {
	const name = (socket.split("/").pop() ?? "").replaceAll(".", "-");
	const dir = dirname(socket);
	if (dir == dirname(defaultSocket)) { return name; }
	let hash: uint32 = 2166136261;
	for (const b of dir.asBytes()) { hash = ((hash ^ (b as uint32)) * 16777619) as uint32; }
	return `${name}-${hash.toString(16).padStart(8, "0")}`;
}

export function keptWorkspacePath(socket: string, defaultSocket: string = defaultSocketPath()): string {
	return `${stateDir()}/workspace-${instanceName(socket, defaultSocket)}.bin`;
}

export function coreLockPath(socket: string, defaultSocket: string = defaultSocketPath()): string {
	return `${stateDir()}/core-${instanceName(socket, defaultSocket)}.lock`;
}

test "a server on the default socket keeps its workspace where it always did, and one on another socket keeps its own" {
	const home = "/tmp/haro-501/haro.sock";
	assert keptWorkspacePath(home, home).endsWith("/workspace-haro-sock.bin");
	const other = keptWorkspacePath("/tmp/check-1/run/haro.sock", home);
	assert other != keptWorkspacePath(home, home) && other.includes("/workspace-haro-sock-");
	assert other != keptWorkspacePath("/tmp/check-2/run/haro.sock", home);
	assert coreLockPath(home, home) != coreLockPath("/tmp/check-1/run/haro.sock", home);
}

export function stateDir(): string {
	const xdg = env.get("XDG_STATE_HOME");
	if (xdg != "") { return `${xdg}/haro`; }
	when (macos) {
		return `${homeDir()}/Library/Logs/haro`;
	} else {
		return `${homeDir()}/.local/state/haro`;
	}
}

export enum Verb {
	Run,
	Start,
	Status,
	Stop,
	Logs,
	Proxy,
	Focus,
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
  agent    record the coding agent running in a pane, so a restarted server types its resume command there:
           agent <claude|codex|agy|opencode|pi> [SESSION_ID] [--args FLAGS] [--pane ID]; agent clear [--pane ID] forgets it;
           with --hook it reads the agent's session hook JSON on stdin (a Claude Code SessionStart and SessionEnd hook:
           "$HARO_SERVER_BIN" agent claude --hook) and does nothing outside a Haro pane
  version  this binary's version, protocol version and libghostty-vt build
  install  install the server from <carried-directory> into <haro-directory>; prints the canonical executable path
  hold     keep the server's terminals running while it restarts: hold --socket PATH, the holder's own socket

options:
  --listen-tailnet[=PORT]      also listen on this machine's tailnet addresses (port 7681 unless given)
  --tailnet-allow-identified   let in every identified tailnet user and tagged device, not only the machine's owner
  --state-dir DIR              where start writes and logs reads the log

HARO_SOCKET names the unix socket; the config file is read as the window reads it.`;

const VERBS: string[] = [
	"run", "start", "status", "stop", "logs", "proxy", "focus", "agent", "version", "help", "install", "hold", "restart",
];
const LISTEN_TAILNET = "--listen-tailnet";
const ALLOW_IDENTIFIED = "--tailnet-allow-identified";
const STATE_DIR = "--state-dir";
const PANE = "--pane";
const ARGS = "--args";
const HOOK = "--hook";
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
		return Result.err(`${LISTEN_TAILNET}=${text}: the port must be 1 to ${MAX_PORT}`);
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

function serving(verb: Verb): boolean {
	return verb == Verb.Run || verb == Verb.Start;
}

export function parseArgs(args: string[]): Result<Invocation, string> {
	if (args.length == 0) { return Result.err(`no command: one of ${VERBS.join(", ")}`); }
	const verb = verbOf(args[0]);
	if (verb === null) { return Result.err(`unknown command ${args[0]}: one of ${VERBS.join(", ")}`); }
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
		socket: null,
	};
	let i = 1;
	while (i < args.length) {
		const arg = args[i];
		i += 1;
		if (arg == LISTEN_TAILNET || arg.startsWith(`${LISTEN_TAILNET}=`)) {
			if (!serving(verb)) { return Result.err(`${arg} belongs to run or start, not ${args[0]}`); }
			got.listenTailnet = true;
			if (arg != LISTEN_TAILNET) { got.tailnetPort = try portOf(arg.slice(LISTEN_TAILNET.length + 1)); }
		} else if (arg == ALLOW_IDENTIFIED) {
			if (!serving(verb)) { return Result.err(`${arg} belongs to run or start, not ${args[0]}`); }
			got.allow = TailnetAllow.Identified;
		} else if (verb == Verb.Focus && got.direction === null && !arg.startsWith("-")) {
			got.direction = try directionOf(arg);
		} else if (verb == Verb.Install && !arg.startsWith("-") && got.carried === null) {
			got.carried = arg;
		} else if (verb == Verb.Install && !arg.startsWith("-") && got.haroDir === null) {
			got.haroDir = arg;
		} else if (verb == Verb.Agent && got.agent === null && !arg.startsWith("-")) {
			got.agent = arg == "clear" ? "" : arg;
		} else if (verb == Verb.Agent && got.agent !== null && got.agent != "" && got.session == "" && !arg.startsWith("-")) {
			got.session = arg;
		} else if (arg == HOOK && verb == Verb.Agent) {
			got.hook = true;
		} else if (arg == ARGS) {
			if (verb != Verb.Agent) { return Result.err(`${ARGS} belongs to agent, not ${args[0]}`); }
			if (i >= args.length) { return Result.err(`${ARGS} needs the agent's flags`); }
			got.agentArgs = args[i];
			i += 1;
		} else if (arg == PANE) {
			if (verb != Verb.Focus && verb != Verb.Agent) { return Result.err(`${PANE} belongs to focus or agent, not ${args[0]}`); }
			if (i >= args.length) { return Result.err(`${PANE} needs a pane id`); }
			got.pane = try paneIdOf(args[i]);
			i += 1;
		} else if (arg == SOCKET) {
			if (verb != Verb.Hold) { return Result.err(`${SOCKET} belongs to hold, not ${args[0]}`); }
			if (i >= args.length || args[i] == "") { return Result.err(`${SOCKET} needs a path`); }
			got.socket = args[i];
			i += 1;
		} else if (arg == DETACH && verb == Verb.Run) {
			got.detach = true;
		} else if (arg == STATE_DIR || arg.startsWith(`${STATE_DIR}=`)) {
			if (verb != Verb.Start && verb != Verb.Logs && verb != Verb.Proxy && verb != Verb.Restart) {
				return Result.err(`${STATE_DIR} belongs to start, logs, proxy or restart, not ${args[0]}`);
			}
			let dir = arg.slice(STATE_DIR.length + 1);
			if (arg == STATE_DIR) {
				if (i >= args.length) { return Result.err(`${STATE_DIR} needs a directory`); }
				dir = args[i];
				i += 1;
			}
			if (dir == "") { return Result.err(`${STATE_DIR} needs a directory`); }
			got.stateDir = dir;
		} else {
			return Result.err(`unknown option ${arg} for ${args[0]}`);
		}
	}
	if (verb == Verb.Focus && got.direction === null) {
		return Result.err("focus needs a direction: left, right, up or down");
	}
	if (verb == Verb.Install && (got.carried === null || got.carried == "")) {
		return Result.err("install needs a carried-directory and a haro-directory");
	}
	if (verb == Verb.Install && (got.haroDir === null || got.haroDir == "")) {
		return Result.err("install needs a haro-directory");
	}
	if (verb == Verb.Agent && got.agent === null) {
		return Result.err("agent needs the agent's name, or clear");
	}
	if (verb == Verb.Hold && got.socket === null) {
		return Result.err(`hold needs ${SOCKET} PATH`);
	}
	return Result.ok(got);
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

export function tailnetChoice(inv: Invocation, config: Config): TailnetChoice | null {
	if (!inv.listenTailnet && !config.serverTailnet) { return null; }
	return { port: inv.tailnetPort ?? config.serverTailnetPort, allow: inv.allow };
}

function refusal(args: string[]): string {
	const got = parseArgs(args);
	return got.ok ? "" : got.error;
}

test "each command parses, and help has three spellings" {
	const cases: string[] = ["run", "start", "status", "stop", "logs", "proxy", "version", "--version", "help", "--help", "-h"];
	const verbs: Verb[] = [
		Verb.Run, Verb.Start, Verb.Status, Verb.Stop, Verb.Logs, Verb.Proxy,
		Verb.Version, Verb.Version, Verb.Help, Verb.Help, Verb.Help,
	];
	for (let i = 0; i < cases.length; i++) {
		const got = parseArgs([cases[i]]);
		assert got.ok && got.value.verb == verbs[i], cases[i];
		assert got.ok && !got.value.listenTailnet && got.value.allow == TailnetAllow.Owner;
	}
}

test "the tailnet listener is off by default, takes the configured port bare, and a port after =" {
	const bare = parseArgs(["run", "--listen-tailnet"]);
	assert bare.ok && bare.value.listenTailnet && bare.value.tailnetPort === null;
	const given = parseArgs(["start", "--listen-tailnet=9001", "--tailnet-allow-identified"]);
	assert given.ok && given.value.tailnetPort == 9001 && given.value.allow == TailnetAllow.Identified;
	assert refusal(["run", "--listen-tailnet=0"]) == "--listen-tailnet=0: the port must be 1 to 65535";
	assert refusal(["run", "--listen-tailnet=65536"]) == "--listen-tailnet=65536: the port must be 1 to 65535";
	assert refusal(["run", "--listen-tailnet=07681"]) == "--listen-tailnet=07681: the port must be 1 to 65535";
	assert refusal(["run", "--listen-tailnet="]) == "--listen-tailnet=: the port must be 1 to 65535";
}

test "a serving option on a command that does not serve is refused naming both" {
	assert refusal(["status", "--listen-tailnet"]) == "--listen-tailnet belongs to run or start, not status";
	assert refusal(["stop", "--tailnet-allow-identified"]) == "--tailnet-allow-identified belongs to run or start, not stop";
	assert refusal(["run", "--state-dir", "/tmp/x"]) == "--state-dir belongs to start, logs, proxy or restart, not run";
	assert refusal(["start", "--detach"]) == "unknown option --detach for start";
}

test "no command, an unknown command and an unknown option are refused" {
	assert refusal([]) == "no command: one of run, start, status, stop, logs, proxy, focus, agent, version, help, install, hold, restart";
	assert refusal(["serve"]) == "unknown command serve: one of run, start, status, stop, logs, proxy, focus, agent, version, help, install, hold, restart";
	assert refusal(["proxy", "--listen-tailnet"]) == "--listen-tailnet belongs to run or start, not proxy";
	assert refusal(["run", "--listen"]) == "unknown option --listen for run";
}

test "the state directory is read with a space or an =, and an empty one is refused" {
	const spaced = parseArgs(["logs", "--state-dir", "/var/haro"]);
	assert spaced.ok && spaced.value.stateDir == "/var/haro";
	const joined = parseArgs(["start", "--state-dir=/var/haro"]);
	assert joined.ok && joined.value.stateDir == "/var/haro";
	assert refusal(["start", "--state-dir"]) == "--state-dir needs a directory";
	assert refusal(["start", "--state-dir="]) == "--state-dir needs a directory";
}

test "start hands its serving options to the detached run" {
	const plain = parseArgs(["start"]);
	assert plain.ok && runArgs(plain.value).join(" ") == "run --detach";
	const full = parseArgs(["start", "--state-dir", "/s", "--listen-tailnet=9001", "--tailnet-allow-identified"]);
	assert full.ok && runArgs(full.value).join(" ") == "run --detach --listen-tailnet=9001 --tailnet-allow-identified";
	const bare = parseArgs(["start", "--listen-tailnet"]);
	assert bare.ok && runArgs(bare.value).join(" ") == "run --detach --listen-tailnet";
	const detached = parseArgs(runArgs(full.value));
	assert detached.ok && detached.value.detach && detached.value.tailnetPort == 9001;
}

test "the flag or the config turns the tailnet on, and the flag's port wins" {
	const off = parseArgs(["run"]);
	assert off.ok && tailnetChoice(off.value, defaults()) === null;
	const configured = { ...defaults(), serverTailnet: true, serverTailnetPort: 9100 };
	const fromConfig = off.ok ? tailnetChoice(off.value, configured) : null;
	assert fromConfig !== null && fromConfig.port == 9100 && fromConfig.allow == TailnetAllow.Owner;
	const flagged = parseArgs(["run", "--listen-tailnet", "--tailnet-allow-identified"]);
	const bare = flagged.ok ? tailnetChoice(flagged.value, defaults()) : null;
	assert bare !== null && bare.port == 7681 && bare.allow == TailnetAllow.Identified;
	const ported = parseArgs(["run", "--listen-tailnet=9001"]);
	const wins = ported.ok ? tailnetChoice(ported.value, configured) : null;
	assert wins !== null && wins.port == 9001;
}

test "focus takes a direction and an optional pane id, and refuses anything else naming it" {
	const bare = parseArgs(["focus", "left"]);
	assert bare.ok && bare.value.verb == Verb.Focus && bare.value.direction == Direction.Left && bare.value.pane === null;
	const named = parseArgs(["focus", "--pane", "7", "down"]);
	const pane = named.ok ? named.value.pane : null;
	assert named.ok && named.value.direction == Direction.Down && pane !== null && pane == (7 as PaneId);
	assert refusal(["focus"]) == "focus needs a direction: left, right, up or down";
	assert refusal(["focus", "west"]) == "focus west: the direction is left, right, up or down";
	assert refusal(["focus", "left", "--pane", "0"]) == "pane id 0: a pane id is a whole number from 1";
	assert refusal(["focus", "left", "--pane"]) == "--pane needs a pane id";
	assert refusal(["focus", "left", "right"]) == "unknown option right for focus";
	assert refusal(["status", "--pane", "2"]) == "--pane belongs to focus or agent, not status";
}

test "agent records a name, a session and flags, and clear forgets" {
	const got = parseArgs(["agent", "claude", "a1-b2", "--args", "--model opus", "--pane", "4"]);
	assert got.ok;
	if (got.ok) {
		assert got.value.verb == Verb.Agent && got.value.agent == "claude" && got.value.session == "a1-b2";
		assert got.value.agentArgs == "--model opus" && got.value.pane !== null && got.value.pane == (4 as PaneId);
	}
	const cleared = parseArgs(["agent", "clear"]);
	assert cleared.ok && cleared.value.agent == "";
	assert refusal(["agent"]) == "agent needs the agent's name, or clear";
	assert refusal(["focus", "left", "--args", "x"]) == "--args belongs to agent, not focus";
}

test "install parses two positional directories" {
	const r = parseArgs(["install", "/tmp/carried", "/tmp/haro"]);
	assert r.ok && r.value.verb == Verb.Install, r.ok ? "" : r.error;
	assert r.ok && r.value.carried == "/tmp/carried" && r.value.haroDir == "/tmp/haro";
}

test "install requires both arguments" {
	assert refusal(["install"]) == "install needs a carried-directory and a haro-directory";
	assert refusal(["install", "/tmp/carried"]) == "install needs a haro-directory";
	assert refusal(["install", "", "/tmp/haro"]) ==
		"install needs a carried-directory and a haro-directory";
	assert refusal(["install", "/tmp/carried", ""]) ==
		"install needs a haro-directory";
}

test "install does not accept options" {
	assert refusal(["install", "/tmp/carried", "/tmp/haro", "--extra"]) == "unknown option --extra for install";
}

test "hold takes the holder's socket, and the socket belongs to hold alone" {
	const got = parseArgs(["hold", "--socket", "/tmp/h.sock"]);
	assert got.ok && got.value.verb == Verb.Hold && got.value.socket == "/tmp/h.sock", got.ok ? "" : got.error;
	assert refusal(["hold"]) == "hold needs --socket PATH";
	assert refusal(["hold", "--socket"]) == "--socket needs a path";
	assert refusal(["run", "--socket", "/tmp/h.sock"]) == "--socket belongs to hold, not run";
}
