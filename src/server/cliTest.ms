import { defaults } from "../config/config";
import { PaneId } from "../workspace/tree";
import { Direction } from "../workspace/workspace";
import { Verb, parseArgs, runArgs, tailnetChoice } from "./cli";
import { TailnetAllow } from "./tailnet";

function refusal(args: string[]): string {
	const got = parseArgs(args);
	return got.ok ? "" : got.error;
}

test "each command parses, and help has three spellings" {
	const cases: string[] = [
		"run",
		"start",
		"status",
		"stop",
		"logs",
		"proxy",
		"version",
		"--version",
		"help",
		"--help",
		"-h",
	];
	const verbs: Verb[] = [
		Verb.Run, Verb.Start, Verb.Status, Verb.Stop, Verb.Logs, Verb.Proxy,
		Verb.Version, Verb.Version, Verb.Help, Verb.Help, Verb.Help,
	];
	for (let i = 0; i < cases.length; i++) {
		const got = parseArgs([cases[i]]);
		assert got.ok && got.value.verb == verbs[i], cases[i];
		assert got.ok &&
			!got.value.listenTailnet &&
			got.value.allow == TailnetAllow.Owner;
	}
}

test "the tailnet listener is off by default, takes the configured port bare, and a port after =" {
	const bare = parseArgs(["run", "--listen-tailnet"]);
	assert bare.ok && bare.value.listenTailnet && bare.value.tailnetPort === null;
	const given = parseArgs([
		"start",
		"--listen-tailnet=9001",
		"--tailnet-allow-identified",
	]);
	assert given.ok &&
		given.value.tailnetPort == 9001 &&
		given.value.allow == TailnetAllow.Identified;
	assert refusal(["run", "--listen-tailnet=0"]) ==
		"--listen-tailnet=0: the port must be 1 to 65535";
	assert refusal(["run", "--listen-tailnet=65536"]) ==
		"--listen-tailnet=65536: the port must be 1 to 65535";
	assert refusal(["run", "--listen-tailnet=07681"]) ==
		"--listen-tailnet=07681: the port must be 1 to 65535";
	assert refusal(["run", "--listen-tailnet="]) ==
		"--listen-tailnet=: the port must be 1 to 65535";
}

test "a serving option on a command that does not serve is refused naming both" {
	assert refusal(["status", "--listen-tailnet"]) ==
		"--listen-tailnet belongs to run or start, not status";
	assert refusal(["stop", "--tailnet-allow-identified"]) ==
		"--tailnet-allow-identified belongs to run or start, not stop";
	assert refusal(["run", "--state-dir", "/tmp/x"]) ==
		"--state-dir belongs to start, logs, proxy or restart, not run";
	assert refusal(["start", "--detach"]) == "unknown option --detach for start";
}

test "no command, an unknown command and an unknown option are refused" {
	assert refusal([]) ==
		"no command: one of run, start, status, stop, logs, proxy, focus, " +
			"resume, agent, version, help, install, hold, restart";
	assert refusal(["serve"]) ==
		"unknown command serve: one of run, start, status, stop, logs, proxy, focus, " +
			"resume, agent, version, help, install, hold, restart";
	assert refusal(["proxy", "--listen-tailnet"]) ==
		"--listen-tailnet belongs to run or start, not proxy";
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
	const full = parseArgs([
		"start",
		"--state-dir",
		"/s",
		"--listen-tailnet=9001",
		"--tailnet-allow-identified",
	]);
	assert full.ok &&
		runArgs(full.value).join(" ") ==
			"run --detach --listen-tailnet=9001 --tailnet-allow-identified";
	const bare = parseArgs(["start", "--listen-tailnet"]);
	assert bare.ok &&
		runArgs(bare.value).join(" ") == "run --detach --listen-tailnet";
	const detached = parseArgs(runArgs(full.value));
	assert detached.ok &&
		detached.value.detach &&
		detached.value.tailnetPort == 9001;
}

test "the flag or the config turns the tailnet on, and the flag's port wins" {
	const off = parseArgs(["run"]);
	assert off.ok && tailnetChoice(off.value, defaults()) === null;
	const configured = {
		...defaults(),
		serverTailnet: true,
		serverTailnetPort: 9100,
	};
	const fromConfig = off.ok ? tailnetChoice(off.value, configured) : null;
	assert fromConfig !== null &&
		fromConfig.port == 9100 &&
		fromConfig.allow == TailnetAllow.Owner;
	const flagged = parseArgs([
		"run",
		"--listen-tailnet",
		"--tailnet-allow-identified",
	]);
	const bare = flagged.ok ? tailnetChoice(flagged.value, defaults()) : null;
	assert bare !== null &&
		bare.port == 7681 &&
		bare.allow == TailnetAllow.Identified;
	const ported = parseArgs(["run", "--listen-tailnet=9001"]);
	const wins = ported.ok ? tailnetChoice(ported.value, configured) : null;
	assert wins !== null && wins.port == 9001;
}

test "focus takes a direction and an optional pane id, and refuses anything else naming it" {
	const bare = parseArgs(["focus", "left"]);
	assert bare.ok &&
		bare.value.verb == Verb.Focus &&
		bare.value.direction == Direction.Left &&
		bare.value.pane === null;
	const named = parseArgs(["focus", "--pane", "7", "down"]);
	const pane = named.ok ? named.value.pane : null;
	assert named.ok &&
		named.value.direction == Direction.Down &&
		pane !== null &&
		pane == (7 as PaneId);
	assert refusal(["focus"]) ==
		"focus needs a direction: left, right, up or down";
	assert refusal(["focus", "west"]) ==
		"focus west: the direction is left, right, up or down";
	assert refusal(["focus", "left", "--pane", "0"]) ==
		"pane id 0: a pane id is a whole number from 1";
	assert refusal(["focus", "left", "--pane"]) == "--pane needs a pane id";
	assert refusal(["focus", "left", "right"]) ==
		"unknown option right for focus";
	assert refusal(["status", "--pane", "2"]) ==
		"--pane belongs to focus, resume or agent, not status";
}

test "agent takes a name, a session and flags" {
	const got = parseArgs([
		"agent",
		"claude",
		"a1-b2",
		"--args",
		"--model opus",
		"--pane",
		"4",
	]);
	assert got.ok;
	if (got.ok) {
		assert got.value.verb == Verb.Agent &&
			got.value.agent == "claude" &&
			got.value.session == "a1-b2";
		assert got.value.agentArgs == "--model opus" &&
			got.value.pane !== null &&
			got.value.pane == (4 as PaneId);
	}
	assert refusal(["agent"]) == "agent needs the agent's name";
	assert refusal(["focus", "left", "--args", "x"]) ==
		"--args belongs to agent, not focus";
}

test "resume takes the words behind -- as they are, and clear forgets" {
	const got = parseArgs(
		["resume", "--pane", "4", "--", "work", "--pane", "", "clear", "--"],
	);
	assert got.ok && got.value.verb == Verb.Resume, got.ok ? "" : got.error;
	assert got.value.pane !== null && got.value.pane == (4 as PaneId);
	assert got.value.command?.join("|") == "work|--pane||clear|--";
	const cleared = parseArgs(["resume", "clear", "--pane", "4"]);
	assert cleared.ok && cleared.value.command?.length == 0;
	assert refusal(["resume"]) == "resume needs -- and a command, or clear";
	assert refusal(["resume", "--"]) == "-- needs a command";
	assert refusal(["resume", "work"]) == "unknown option work for resume";
	assert refusal(["resume", "clear", "--", "work"]) ==
		"unknown option -- for resume";
}

test "install parses two positional directories" {
	const r = parseArgs(["install", "/tmp/carried", "/tmp/haro"]);
	assert r.ok && r.value.verb == Verb.Install, r.ok ? "" : r.error;
	assert r.ok &&
		r.value.carried == "/tmp/carried" &&
		r.value.haroDir == "/tmp/haro";
}

test "install requires both arguments" {
	assert refusal(["install"]) ==
		"install needs a carried-directory and a haro-directory";
	assert refusal(["install", "/tmp/carried"]) ==
		"install needs a haro-directory";
	assert refusal(["install", "", "/tmp/haro"]) ==
		"install needs a carried-directory and a haro-directory";
	assert refusal(["install", "/tmp/carried", ""]) ==
		"install needs a haro-directory";
}

test "install does not accept options" {
	assert refusal(["install", "/tmp/carried", "/tmp/haro", "--extra"]) ==
		"unknown option --extra for install";
}

test "hold takes the holder's socket, and the socket belongs to hold alone" {
	const got = parseArgs(["hold", "--socket", "/tmp/h.sock"]);
	assert got.ok &&
		got.value.verb == Verb.Hold &&
		got.value.socket == "/tmp/h.sock", got.ok ? "" : got.error;
	assert refusal(["hold"]) == "hold needs --socket PATH";
	assert refusal(["hold", "--socket"]) == "--socket needs a path";
	assert refusal(["run", "--socket", "/tmp/h.sock"]) ==
		"--socket belongs to hold, not run";
}
