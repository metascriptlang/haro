import { chmod, ensureDir, writeFile } from "std/fs";
import { cwd } from "std/process";
import { tailnetHost } from "./address";
import { runCli, runCliPolled } from "./command";
import { TailnetAllow, TailnetFault } from "./identity";
import { listenAddress } from "./listen";
import { ME, TESTDATA, faultOf } from "./rig";
import {
	admittedVia,
	peerAllowed,
	peers,
	statusVia,
	tailnetSelf,
} from "./tailscale";

when (!windows) {
	test "a slow whois runs off the loop, so the loop keeps turning while it answers" {
		const dir = `${cwd()}/out/slowWhois`;
		assert ensureDir(dir).ok;
		const script = `${dir}/tailscale`;
		assert writeFile(
			script,
			`#!/bin/sh\nsleep 1\ncat '${cwd()}/${TESTDATA}whoisOwn.json'\n`,
		).ok;
		assert chmod(script, 0o755).ok;
		let ticks = 0;
		const timer = setInterval((): void => { ticks += 1; }, 10);
		const started = performance.now();
		const r = await admittedVia(
			[script],
			"100.100.1.2:5000",
			ME,
			TailnetAllow.Owner,
		);
		clearInterval(timer);
		assert r.ok, r.ok ? "" : r.error.detail;
		assert performance.now() - started >= 900;
		assert ticks >= 20, `${ticks}`;
		const began = performance.now();
		const hung = await runCliPolled(["/bin/sh"], ["-c", "sleep 10"], 200);
		assert faultOf(hung) == TailnetFault.Timeout;
		assert performance.now() - began < 5000;
	}
}

test "a non-tailnet remote is refused before asking Tailscale" {
	const r = await peerAllowed("203.0.113.9:22", ME, TailnetAllow.Identified);
	assert faultOf(r) == TailnetFault.NotTailnetAddress;
}

test "no CLI at any candidate is CliMissing naming each" {
	const r = runCli(
		["/nonexistent/tailscale", "haro-no-such-tailscale-cli"],
		["status"],
		1000,
	);
	assert faultOf(r) == TailnetFault.CliMissing;
	assert !r.ok && r.error.detail.contains("/nonexistent/tailscale");
	const status = statusVia(["/nonexistent/tailscale"]);
	assert faultOf(status) == TailnetFault.CliMissing;
}

when (!windows) {
	test "a CLI that fails reports its stderr, and one that hangs times out" {
		const failed = runCli(
			["/bin/sh"],
			["-c", "echo peer not found >&2; exit 1"],
			5000,
		);
		assert faultOf(failed) == TailnetFault.CliFailed;
		assert !failed.ok && failed.error.detail == "peer not found";
		const stopped = statusVia(["false"]);
		assert faultOf(stopped) == TailnetFault.NotRunning;
		const started = performance.now();
		const hung = runCli(["/bin/sh"], ["-c", "sleep 10"], 200);
		assert faultOf(hung) == TailnetFault.Timeout;
		assert performance.now() - started < 5000;
		const said = runCli(["/bin/sh"], ["-c", "echo '{\"a\":1}'"], 5000);
		assert said.ok && said.value == '{"a":1}\n';
	}
}

test "live: this host's Tailscale answers or says it is not running" {
	const self = tailnetSelf();
	if (!self.ok) {
		const fault = self.error.fault;
		assert fault == TailnetFault.CliMissing || fault == TailnetFault.NotRunning;
		return;
	}
	const me = self.value;
	assert tailnetHost(`${listenAddress(me)}:1`).ok;
	const own = await peerAllowed(`${me.ipv4}:1`, me, TailnetAllow.Identified);
	assert own.ok;
	assert peers().ok;
}
