import { PaneId } from "./tree";
import { ProgramNeed, ProgramReport, ProgramState } from "../vt/programStatus";

export struct PaneContext {
	pane: PaneId;
	cwd: string;
	root: string;
	folder: string;
	repo: string;
	branch: string;
	programs: ProgramReport[];
	turns: uint64;
	seen: uint64;
	error: string;
}

export function empty(this typeof PaneContext, pane: PaneId): PaneContext {
	return {
		pane: pane, cwd: "", root: "", folder: "", repo: "", branch: "",
		programs: [], turns: 0, seen: 0, error: "",
	};
}

export function copied(this context: PaneContext): PaneContext {
	return { ...context, programs: [...context.programs] };
}

export function folderName(path: string, home: string = ""): string {
	let end = path.length;
	while (end > 1 && (path[end - 1] == "/" || path[end - 1] == "\\")) {
		end -= 1;
	}
	const clean = path.slice(0, end);
	if (home != "" && clean == home) { return "~"; }
	const slash = Math.max(clean.lastIndexOf("/"), clean.lastIndexOf("\\"));
	return slash < 0 ? clean : slash == end - 1 ? clean : clean.slice(slash + 1);
}

test "folder labels preserve roots, unicode and worktree names" {
	assert folderName("/src/haro-wt-ui/") == "haro-wt-ui";
	assert folderName("/src/ứng dụng") == "ứng dụng";
	assert folderName("/home/me", "/home/me") == "~";
	assert folderName("/") == "/";
	assert folderName("C:\\work\\haro\\") == "haro";
	assert folderName("") == "";
}

test "copied pane context does not lend its report collection" {
	let context = PaneContext.empty(1 as PaneId);
	context.programs.push({
		id: "", state: ProgramState.Working, need: ProgramNeed.None,
		progress: -1, app: "pi", title: "before", message: "",
	});
	const copy = context.copied();
	context.programs[0].title = "after";
	assert copy.pane == context.pane;
	assert copy.programs[0].title == "before";
}
