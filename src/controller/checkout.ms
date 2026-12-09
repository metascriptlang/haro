import { dirname } from "std/fs/path";
import { folderName } from "../workspace/paneContext";
import { envPairs } from "std/process";
import { runPolled } from "../process/polled";

const GIT_TIMEOUT_MS: int32 = 1500;
const GIT_NETWORK_TIMEOUT_MS: int32 = 120000;
const GIT_OUTPUT_BYTES: int32 = 32768;

struct GitOutput {
	text: string;
	code: int64;
	error: string;
}

export struct Checkout {
	root: string;
	repo: string;
	branch: string;
	upstream: string;
	ahead: int32;
	behind: int32;
	error: string;
}

export struct Tracking {
	upstream: string;
	ahead: int32;
	behind: int32;
}

export const UNTRACKED: Tracking = { upstream: "", ahead: 0, behind: 0 };

async function gitValue(directory: string, args: string[]): Promise<GitOutput> {
	return await gitRun(directory, args, {}, GIT_TIMEOUT_MS);
}

async function gitRun(
	directory: string, args: string[], env: Record<string, string>, timeoutMs: int32,
): Promise<GitOutput> {
	const ran = await runPolled("git", ["-C", directory, ...args],
		env.size == 0 ? {} : { env: env }, timeoutMs, GIT_OUTPUT_BYTES);
	return {
		text: ran.stdout.endsWith("\n") ? ran.stdout.slice(0, ran.stdout.length - 1) : ran.stdout,
		code: ran.code,
		error: ran.error != "" ? ran.error : ran.stderr.trim(),
	};
}

export async function checkoutOf(directory: string): Promise<Checkout> {
	const none: Checkout = {
		root: "", repo: "", branch: "", upstream: "", ahead: 0, behind: 0, error: "",
	};
	if (directory == "") { return none; }
	if (directory.includes("\u{0}")) {
		return { ...none, error: "Git metadata directory contains NUL" };
	}
	const root = await gitValue(directory, ["rev-parse", "--show-toplevel"]);
	if (root.code != 0) {
		return {
			...none,
			error: root.error.includes("not a git repository") ? "" : root.error,
		};
	}
	const common = await gitValue(directory, [
		"rev-parse", "--path-format=absolute", "--git-common-dir",
	]);
	const branch = await gitValue(directory, [
		"symbolic-ref", "--quiet", "--short", "HEAD",
	]);
	const tracked = branch.code == 0 ? await trackingOf(root.text, branch.text) : UNTRACKED;
	return {
		root: root.text,
		upstream: tracked.upstream, ahead: tracked.ahead, behind: tracked.behind,
		repo: common.code == 0
			? folderName(common.text) == ".git"
				? folderName(dirname(common.text)) : folderName(root.text)
			: "",
		branch: branch.code == 0 ? branch.text : "",
		error: common.code != 0 ? common.error :
			branch.code != 0 && branch.code != 1 ? branch.error : "",
	};
}

export function parsedTrack(line: string): Tracking {
	const tab = line.indexOf("\t");
	const upstream = tab < 0 ? line : line.slice(0, tab);
	const track = tab < 0 ? "" : line.slice(tab + 1).trim();
	if (upstream == "" || track == "gone") { return UNTRACKED; }
	let ahead: int32 = 0;
	let behind: int32 = 0;
	for (const part of track.split(",")) {
		const words = part.trim().split(" ");
		if (words.length != 2) { continue; }
		const count = parseInt(words[1]) as int32;
		if (words[0] == "ahead") { ahead = count; }
		if (words[0] == "behind") { behind = count; }
	}
	return { upstream: upstream, ahead: ahead, behind: behind };
}

export async function trackingOf(root: string, branch: string): Promise<Tracking> {
	if (branch == "") { return UNTRACKED; }
	const read = await gitValue(root, [
		"for-each-ref", "--format=%(upstream:short)%09%(upstream:track,nobracket)",
		`refs/heads/${branch}`,
	]);
	return read.code == 0 ? parsedTrack(read.text) : UNTRACKED;
}

function networkEnv(): Record<string, string> {
	const vars = envPairs();
	vars.set("GIT_TERMINAL_PROMPT", "0");
	vars.set("GIT_EDITOR", "true");
	if (!vars.has("GIT_SSH_COMMAND")) { vars.set("GIT_SSH_COMMAND", "ssh -oBatchMode=yes"); }
	return vars;
}

function failure(step: string, out: GitOutput): string {
	const said = out.error != "" ? out.error : out.text.trim() != "" ? out.text.trim() : `exit ${out.code}`;
	return `git ${step}: ${said}`;
}

async function mergeFailure(root: string, upstream: string, merged: GitOutput): Promise<string> {
	const conflicted = await gitValue(root, ["diff", "--name-only", "--diff-filter=U"]);
	if (conflicted.code != 0 || conflicted.text == "") { return failure("merge", merged); }
	return `conflict with ${upstream} in ${conflicted.text.split("\n").join(", ")}: resolve and commit, or git merge --abort`;
}

export async function syncCheckout(root: string, branch: string): Promise<string> {
	if (branch == "") { return "a detached HEAD has no upstream to sync with"; }
	const remote = await gitValue(root, ["config", "--get", `branch.${branch}.remote`]);
	const merge = await gitValue(root, ["config", "--get", `branch.${branch}.merge`]);
	if (remote.code != 0 || merge.code != 0 || remote.text == "" || merge.text == "") {
		return `branch ${branch} tracks no upstream`;
	}
	const env = networkEnv();
	const fetched = await gitRun(root, ["fetch", "--quiet", "--prune", remote.text], env, GIT_NETWORK_TIMEOUT_MS);
	if (fetched.code != 0) { return failure("fetch", fetched); }
	const before = await trackingOf(root, branch);
	if (before.upstream == "") { return `the upstream of ${branch} is gone from ${remote.text}`; }
	if (before.behind > 0) {
		const args = before.ahead == 0
			? ["merge", "--ff-only", "--quiet", before.upstream]
			: ["merge", "--no-edit", "--quiet", before.upstream];
		const merged = await gitRun(root, args, env, GIT_NETWORK_TIMEOUT_MS);
		if (merged.code != 0) { return await mergeFailure(root, before.upstream, merged); }
	}
	const after = await trackingOf(root, branch);
	if (after.ahead > 0) {
		const pushed = await gitRun(root, ["push", "--quiet", remote.text, `HEAD:${merge.text}`], env, GIT_NETWORK_TIMEOUT_MS);
		if (pushed.code != 0) { return failure("push", pushed); }
	}
	return "";
}
