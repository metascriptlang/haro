import { PaneId } from "./tree";
import { ProgramNeed, ProgramReport, ProgramState } from "../vt/programStatus";

export struct PaneContext {
	pane: PaneId;
	cwd: string;
	root: string;
	folder: string;
	repo: string;
	branch: string;
	upstream: string;
	ahead: int32;
	behind: int32;
	syncing: boolean;
	programs: ProgramReport[];
	turns: uint64;
	seen: uint64;
	foreground: string[];
	error: string;
	resumes: string;
}

export const FOREGROUND_WORDS: int32 = 32;
export const FOREGROUND_WORD_UNITS: int32 = 1024;

function cut(word: string): string {
	if (word.length <= FOREGROUND_WORD_UNITS) { return word; }
	const end = FOREGROUND_WORD_UNITS;
	const high = word.charCodeAt(end - 1);
	return word.slice(0, high >= 0xd800 && high <= 0xdbff ? end - 1 : end);
}

export function bounded(argv: string[]): string[] {
	return argv.slice(0, FOREGROUND_WORDS).map(cut);
}

export function empty(this typeof PaneContext, pane: PaneId): PaneContext {
	return {
		pane: pane, cwd: "", root: "", folder: "", repo: "", branch: "",
		upstream: "", ahead: 0, behind: 0, syncing: false,
		programs: [], turns: 0, seen: 0, foreground: [], error: "", resumes: "",
	};
}

export function copied(this context: PaneContext): PaneContext {
	return {
		...context,
		programs: [...context.programs],
		foreground: [...context.foreground],
	};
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

test "a foreground command line is kept to its first words, whole characters only" {
	const many: string[] = [];
	for (let i: int32 = 0; i < FOREGROUND_WORDS + 5; i++) { many.push(`w${i}`); }
	assert bounded(many).length == FOREGROUND_WORDS;
	const long = "a".repeat(FOREGROUND_WORD_UNITS - 1) + "🚀";
	const kept = bounded([long])[0];
	assert kept.length == FOREGROUND_WORD_UNITS - 1;
	assert bounded(["claude", "--resume"]).join(" ") == "claude --resume";
}
