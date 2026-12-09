import { ensureDir, exists, isDir, removeAll, writeFile } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { spawn } from "std/process";
import { checkoutOf, parsedTrack, syncCheckout } from "./checkout";
import { folderName } from "../workspace/paneContext";

function git(args: string[]): void {
	const started = spawn("git", args);
	if (!started.ok) { throw new Error(`git start: ${started.error.message}`); }
	const child = started.value;
	child.closeStdin();
	try {
		const ended = child.wait(3000);
		if (!ended.ok) { throw new Error(`git wait: ${ended.error.message}`); }
		if (ended.value.code != 0 || ended.value.signal != 0) {
			throw new Error(`git ${args.join(" ")}: ${child.takeStderr()}`);
		}
	} finally { child.close(); }
}

test "Git context distinguishes non-Git folders, checkout roots, worktrees and detached HEAD" {
	const base = join(tmpDir(), `haro-checkout-${Date.now()}`);
	assert !exists(base);
	assert ensureDir(base).ok;
	try {
		const ordinary = await checkoutOf(base);
		assert ordinary.root == "" && ordinary.error == "";
		const repository = join(base, "repository");
		const nested = join(repository, "nested");
		assert ensureDir(nested).ok;
		git(["init", "--quiet", "--initial-branch=main", repository]);
		git(["-C", repository, "-c", "user.name=Haro test",
			"-c", "user.email=haro-test@example.invalid", "commit",
			"--quiet", "--allow-empty", "-m", "initial"]);
		const first = await checkoutOf(nested);
		assert first.error == "", first.error;
		assert isDir(first.root) && folderName(first.root) == "repository";
		assert first.repo == "repository" && first.branch == "main";
		const worktree = join(base, "topic-checkout");
		git(["-C", repository, "worktree", "add", "--quiet", "-b",
			"topic", worktree]);
		const topic = await checkoutOf(worktree);
		assert topic.error == "", topic.error;
		assert folderName(topic.root) == "topic-checkout";
		assert topic.repo == "repository" && topic.branch == "topic";
		git(["-C", worktree, "checkout", "--quiet", "--detach"]);
		const detached = await checkoutOf(worktree);
		assert detached.error == "", detached.error;
		assert detached.repo == "repository" && detached.branch == "";
	} finally {
		assert removeAll(base).ok;
	}
}

test "a branch's upstream track reads as its ahead and behind counts, and a gone or missing upstream as none" {
	const both = parsedTrack("origin/main\tahead 7, behind 2");
	assert both.upstream == "origin/main" && both.ahead == 7 && both.behind == 2;
	const level = parsedTrack("origin/main\t");
	assert level.upstream == "origin/main" && level.ahead == 0 && level.behind == 0;
	const behind = parsedTrack("origin/topic\tbehind 3");
	assert behind.ahead == 0 && behind.behind == 3;
	assert parsedTrack("origin/old\tgone").upstream == "";
	assert parsedTrack("\t").upstream == "";
}

function committed(dir: string, message: string): void {
	git(["-C", dir, "-c", "user.name=Haro test", "-c", "user.email=haro-test@example.invalid",
		"commit", "--quiet", "--allow-empty", "-m", message]);
}

test "a checkout counts its commits against its upstream, and a sync takes the upstream's and pushes its own" {
	const base = join(tmpDir(), `haro-sync-${Date.now()}`);
	assert ensureDir(base).ok;
	try {
		const remote = join(base, "remote.git");
		const mine = join(base, "mine");
		const theirs = join(base, "theirs");
		git(["init", "--quiet", "--bare", "--initial-branch=main", remote]);
		git(["clone", "--quiet", remote, theirs]);
		committed(theirs, "first");
		git(["-C", theirs, "push", "--quiet", "origin", "HEAD:main"]);
		git(["clone", "--quiet", remote, mine]);
		const level = await checkoutOf(mine);
		assert level.upstream == "origin/main" && level.ahead == 0 && level.behind == 0, level.upstream;
		committed(mine, "mine");
		committed(theirs, "theirs");
		git(["-C", theirs, "push", "--quiet", "origin", "HEAD:main"]);
		git(["-C", mine, "fetch", "--quiet"]);
		const diverged = await checkoutOf(mine);
		assert diverged.ahead == 1 && diverged.behind == 1, `${diverged.ahead} ${diverged.behind}`;
		const failed = await syncCheckout(mine, "main");
		assert failed == "", failed;
		const synced = await checkoutOf(mine);
		assert synced.ahead == 0 && synced.behind == 0, `${synced.ahead} ${synced.behind}`;
		git(["-C", theirs, "pull", "--quiet", "--ff-only"]);
		const back = await checkoutOf(theirs);
		assert back.ahead == 0 && back.behind == 0;
		git(["-C", mine, "checkout", "--quiet", "-b", "loose"]);
		const loose = await checkoutOf(mine);
		assert loose.upstream == "" && loose.branch == "loose";
		const refused = await syncCheckout(mine, "loose");
		assert refused == "branch loose tracks no upstream", refused;
	} finally {
		assert removeAll(base).ok;
	}
}

function edited(dir: string, file: string, text: string): void {
	if (!writeFile(join(dir, file), text).ok) { throw new Error(`write ${file}`); }
	git(["-C", dir, "add", file]);
	git(["-C", dir, "-c", "user.name=Haro test", "-c", "user.email=haro-test@example.invalid",
		"commit", "--quiet", "-m", text]);
}

test "a sync whose merge conflicts names the conflicted files, pushes nothing and leaves the merge to finish" {
	const base = join(tmpDir(), `haro-conflict-${Date.now()}`);
	assert ensureDir(base).ok;
	try {
		const remote = join(base, "remote.git");
		const mine = join(base, "mine");
		const theirs = join(base, "theirs");
		git(["init", "--quiet", "--bare", "--initial-branch=main", remote]);
		git(["clone", "--quiet", remote, theirs]);
		edited(theirs, "notes.txt", "first\n");
		git(["-C", theirs, "push", "--quiet", "origin", "HEAD:main"]);
		git(["clone", "--quiet", remote, mine]);
		edited(theirs, "notes.txt", "theirs\n");
		git(["-C", theirs, "push", "--quiet", "origin", "HEAD:main"]);
		edited(mine, "notes.txt", "mine\n");
		const failed = await syncCheckout(mine, "main");
		assert failed.includes("conflict") && failed.includes("notes.txt"), failed;
		assert exists(join(join(mine, ".git"), "MERGE_HEAD")), "the merge is left for the person to finish";
		const after = await checkoutOf(mine);
		assert after.ahead == 1 && after.behind == 1, `${after.ahead} ${after.behind}`;
	} finally {
		assert removeAll(base).ok;
	}
}
