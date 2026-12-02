import { dirname } from "std/fs/path";
import { folderName } from "../workspace/paneContext";
import { runPolled } from "../process/polled";

const GIT_TIMEOUT_MS: int32 = 1500;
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
	error: string;
}

async function gitValue(directory: string, args: string[]): Promise<GitOutput> {
	const ran = await runPolled("git", ["-C", directory, ...args], {}, GIT_TIMEOUT_MS, GIT_OUTPUT_BYTES);
	return {
		text: ran.stdout.endsWith("\n") ? ran.stdout.slice(0, ran.stdout.length - 1) : ran.stdout,
		code: ran.code,
		error: ran.error != "" ? ran.error : ran.stderr.trim(),
	};
}

export async function checkoutOf(directory: string): Promise<Checkout> {
	const none: Checkout = { root: "", repo: "", branch: "", error: "" };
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
	return {
		root: root.text,
		repo: common.code == 0
			? folderName(common.text) == ".git"
				? folderName(dirname(common.text)) : folderName(root.text)
			: "",
		branch: branch.code == 0 ? branch.text : "",
		error: common.code != 0 ? common.error :
			branch.code != 0 && branch.code != 1 ? branch.error : "",
	};
}
