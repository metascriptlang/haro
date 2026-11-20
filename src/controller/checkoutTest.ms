import { ensureDir, exists, isDir, removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { spawn } from "std/process";
import { checkoutOf } from "./checkout";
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
