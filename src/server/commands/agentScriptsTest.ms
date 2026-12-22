import { chmod, ensureDir, writeFile } from "std/fs";
import { cwd, env, spawn } from "std/process";
import { ChildStream } from "std/process/child";
import { PANE_ID_ENV, SERVER_BIN_ENV } from "../../controller/ptySpec";

when (!windows) {
	function reported(name: string, args: string[], hook: string = ""): string {
		const dir = `${cwd()}/out/agentScripts`;
		const server = `${dir}/server`;
		if (
			!ensureDir(dir).ok ||
			!writeFile(server, `#!/bin/sh\nIFS='|'; echo "$*"\n`).ok ||
			!chmod(server, 493).ok
		) {
			throw new Error(`cannot write ${server}`);
		}
		const _server = env.set(SERVER_BIN_ENV, server);
		const _pane = env.set(PANE_ID_ENV, "4");
		const script = `${cwd()}/assets/agents/${name}.sh`;
		const started = spawn("sh", [script, ...args], { mergeStderr: true });
		if (!started.ok) { throw new Error(started.error.message); }
		const child = started.value;
		try {
			const _sent = child.write(hook, 5000);
			child.closeStdin();
			let out = "";
			while (true) {
				const got = child.read(ChildStream.Stdout, 5000);
				if (!got.ok) { throw new Error(`${name}: ${got.error.message}`); }
				if (got.value.ended) { break; }
				out += got.value.data;
			}
			const ended = child.wait(5000);
			if (!ended.ok || ended.value.code != 0) {
				throw new Error(`${name} failed: ${out}`);
			}
			return out.trim();
		} finally {
			child.close();
		}
	}

	function recorded(name: string, args: string[], hook: string = ""): string {
		const said = reported(name, args, hook);
		const head = "resume|--pane|4|--|";
		return said.startsWith(head) ? said.slice(head.length) : said;
	}

	const FORGOTTEN = "resume|clear|--pane|4";

	test "each agent's script reports the command that opens its session, or its last one" {
		assert recorded("claude", ["s1", "--model opus"]) ==
			"claude|--model|opus|--resume|s1";
		assert recorded("claude", ["", ""]) == "claude|--continue";
		assert recorded("codex", ["s1", ""]) == "codex|resume|s1";
		assert recorded("codex", ["", ""]) == "codex|resume|--last";
		assert recorded("agy", ["s1", ""]) == "agy|--conversation|s1";
		assert recorded("agy", ["", ""]) == "agy|--continue";
		assert recorded("opencode", ["s1", ""]) == "opencode|--session|s1";
		assert recorded("opencode", ["", ""]) == "opencode|--continue";
		assert recorded("pi", ["s1", ""]) == "pi|--session|s1";
		assert recorded("pi", ["", ""]) == "pi|--continue";
	}

	test "an agent keeps the flags its pane runs it with, without its session, its prompt or an unsafe value" {
		assert recorded("claude", [
			"s1", "", "node", "/opt/lib/node_modules/@anthropic-ai/claude-code/cli.js",
			"--model", "opus", "--resume", "old", "fix the --bug", "--verbose",
		]) == "claude|--model|opus|--verbose|--resume|s1";
		assert recorded("claude", ["", "", "claude", "--settings", "$(id)", "-c"]) ==
			"claude|--continue";
		assert recorded("pi", ["", "", "/usr/bin/pi", "--model", "m", "--session=old"]) ==
			"pi|--model|m|--continue";
		assert recorded("codex", ["s1", "", "codex", "resume", "old", ""]) ==
			"codex|resume|s1";
		assert recorded("pi", ["s1", "", "-zsh", "--login"]) == "pi|--session|s1";
	}

	test "an agent started for one answer leaves nothing to open again" {
		assert recorded("claude", ["s1", "", "claude", "-p", "say hi"]) == FORGOTTEN;
		assert recorded("opencode", ["s1", "", "opencode", "run", "x"]) == FORGOTTEN;
	}

	test "a session hook records its session, a person's exit forgets it, and a sub-agent or a shutdown is skipped" {
		const heard = (json: string): string =>
			recorded("claude", ["--hook", "", "claude"], json);
		assert heard(`{"session_id": "a1-b2",\n"hook_event_name":"SessionStart"}`) ==
			"claude|--resume|a1-b2";
		assert heard(`{"session_id":"a1","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}`) ==
			FORGOTTEN;
		assert heard(`{"session_id":"a1","hook_event_name":"SessionEnd","reason":"other"}`) == "";
		assert heard(`{"session_id":"a1","agent_id":"sub"}`) == "";
		assert heard(`{"session_id":"a;b"}`) == "";
		assert heard("not json") == "";
		assert heard(`{"sessionId":"p-1"}`) == "claude|--resume|p-1";
	}
}
