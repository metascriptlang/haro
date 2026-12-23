import { PaneId } from "../workspace/tree";

export struct ResumeRecord {
	pane: PaneId;
	command: string[];
}

const MAX_WORDS: int32 = 64;
const MAX_BYTES: int32 = 8192;

const SHELLS: string[] = [
	"bash", "zsh", "fish", "sh", "dash", "nu", "ksh", "tcsh",
	"pwsh", "pwsh.exe", "powershell", "powershell.exe", "cmd", "cmd.exe",
	"bash.exe", "nu.exe",
];

function every(text: string, allowed: (c: int32) => boolean): boolean {
	for (let i = 0; i < text.length; i++) {
		if (!allowed(text.charCodeAt(i))) { return false; }
	}
	return true;
}

function nameChar(c: int32): boolean {
	return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) ||
		c == 45 || c == 46 || c == 95;
}

function plainChar(c: int32): boolean {
	return nameChar(c) || c == 47 || c == 58 || c == 61;
}

function typable(c: int32): boolean {
	return c >= 32 && c != 39 && !(c >= 127 && c <= 159);
}

export function commandRefusal(command: string[]): string {
	if (command.length == 0) { return "a resume command holds at least one word"; }
	if (command.length > MAX_WORDS) {
		return `a resume command holds at most ${MAX_WORDS} words`;
	}
	let bytes: int64 = 0;
	for (const word of command) { bytes += word.byteLength; }
	if (bytes > MAX_BYTES) {
		return `a resume command holds at most ${MAX_BYTES} bytes`;
	}
	const program = command[0];
	if (program == "" || program.startsWith("-") || !every(program, nameChar)) {
		return `a resume command starts with a program's name, not ${program}`;
	}
	if (!command.every((word: string): boolean => every(word, typable))) {
		return "a resume command holds no control character and no '";
	}
	return "";
}

function typedWord(word: string): string {
	const plain = word != "" && !word.startsWith("=") && every(word, plainChar);
	return plain ? word : `'${word}'`;
}

export function typedLine(command: string[]): string {
	return command.map(typedWord).join(" ");
}

export function programName(foreground: string[]): string {
	if (foreground.length == 0) { return ""; }
	const first = foreground[0];
	const slash = Math.max(first.lastIndexOf("/"), first.lastIndexOf("\\"));
	const name = first.slice(slash + 1);
	return name.startsWith("-") ? name.slice(1) : name;
}

export function runsShell(foreground: string[]): boolean {
	return SHELLS.includes(programName(foreground).toLowerCase());
}

test "a resume command is typed as it was given, a word a shell would read otherwise in quotes" {
	assert typedLine(["work", "--model=opus", "--resume", "a1-b2"]) ==
		"work --model=opus --resume a1-b2";
	assert typedLine(["work", "$(id)", "", "two words", "=x", "C:\\a", "\u{e9}"]) ==
		"work '$(id)' '' 'two words' '=x' 'C:\\a' '\u{e9}'";
}

test "a command a shell could not take as typed is refused" {
	assert commandRefusal(["work.sh", "--resume", "$(id); rm", "\u{e9}"]) == "";
	const refused: string[][] = [
		[], [""], ["/usr/bin/work"], ["a b"], ["-work"], ["work;id"],
		["work", "a\nb"], ["work", "a\x1bb"], ["work", "it's"],
		["work", "x".repeat(MAX_BYTES)],
	];
	for (const command of refused) {
		assert commandRefusal(command) != "", command.join("|").slice(0, 40);
	}
	const words: string[] = [];
	for (let i = 0; i <= MAX_WORDS; i++) { words.push("w"); }
	assert commandRefusal(words) != "" && commandRefusal(words.slice(1)) == "";
}

test "only a shell in the foreground takes a resume" {
	assert runsShell(["-zsh"]) && runsShell(["/bin/bash", "-l"]) && runsShell(["fish"]);
	assert !runsShell(["work", "--resume", "x"]) && !runsShell([]) && !runsShell(["nvim"]);
	assert runsShell(["C:\\Program Files\\PowerShell\\7\\pwsh.exe"]) && runsShell(["C:\\Windows\\system32\\CMD.EXE"]);
	assert programName(["-zsh"]) == "zsh" && programName([]) == "";
	assert programName(["/opt/homebrew/bin/nvim", "notes.md"]) == "nvim";
}
