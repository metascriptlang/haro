import { ChildStream, ProcessErrorKind, spawn } from "std/process";
import { dirname } from "std/fs/path";
import { folderName } from "../workspace/paneContext";

const GIT_TIMEOUT_MS: int32 = 1500;
const GIT_OUTPUT_BYTES: int32 = 32768;

struct GitOutput {
	text: string;
	code: int32;
	error: string;
}

export struct Checkout {
	root: string;
	repo: string;
	branch: string;
	error: string;
}

async function gitValue(directory: string, args: string[]): Promise<GitOutput> {
	const started = spawn("git", ["-C", directory, ...args]);
	if (!started.ok) {
		return { text: "", code: -1, error: started.error.message };
	}
	const child = started.value;
	child.closeStdin();
	const deadline = performance.now() + GIT_TIMEOUT_MS;
	let text = "";
	let errors = "";
	let ended = false;
	try {
		while (performance.now() < deadline) {
			const read = child.read(ChildStream.Stdout, 0);
			if (read.ok) {
				text += read.value.data;
				ended = read.value.ended;
			} else if (read.error.kind != ProcessErrorKind.Timeout) {
				return { text: "", code: -1, error: read.error.message };
			}
			errors += child.takeStderr();
			if (text.byteLength + errors.byteLength > GIT_OUTPUT_BYTES) {
				return { text: "", code: -1, error: "Git metadata output limit" };
			}
			const status = child.wait(0);
			if (ended && status.ok) {
				const value = text.endsWith("\n")
					? text.slice(0, text.length - 1) : text;
				return {
					text: value,
					code: status.value.signal == 0 ? status.value.code : -1,
					error: errors.trim(),
				};
			}
			if (!status.ok && status.error.kind != ProcessErrorKind.Timeout) {
				return { text: "", code: -1, error: status.error.message };
			}
			await sleepAsync(5);
		}
		return { text: "", code: -1, error: "Git metadata timed out" };
	} finally {
		child.close();
	}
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
