import { exists } from "std/fs";
import { dirname } from "std/fs/path";
import { configPath } from "../../config/paths";

export interface ViewDesktop {
	showTitle: (title: string) => void;
	restoreTitle: () => void;
	showBadge: (count: int32) => void;
	restoreBadge: () => void;
	playSound: (path: string) => Result<void, string>;
	pickFolder: (prompt: string) => string | null;
}

let desktop: ViewDesktop | null = null;
let titleHeld: string | null = null;
let badgeHeld: int32 | null = null;

export function useDesktop(d: ViewDesktop | null): void {
	desktop = d;
	titleHeld = null;
	badgeHeld = null;
}

export function viewHoldsTitle(): boolean {
	return titleHeld !== null;
}

export function viewHoldsBadge(): boolean {
	return badgeHeld !== null;
}

export function setViewTitle(title: string | null): Result<void, string> {
	const d = desktop;
	if (d === null) {
		return Result.err("setWindowTitle: no window is open to title");
	}
	titleHeld = title;
	if (title === null) {
		d.restoreTitle();
	} else {
		d.showTitle(title);
	}
	return Result.ok(null);
}

export function setViewBadge(text: string | null): Result<void, string> {
	const d = desktop;
	if (d === null) {
		return Result.err("setBadge: no window is open to badge");
	}
	if (text === null || text == "") {
		badgeHeld = null;
		d.restoreBadge();
		return Result.ok(null);
	}
	const count = text.parseInt();
	if (`${count}` != text || count < 0 || count > 2147483647) {
		return Result.err(
			`setBadge: the Dock badge shows a count, and "${text}" is not one`,
		);
	}
	badgeHeld = count as int32;
	d.showBadge(count as int32);
	return Result.ok(null);
}

export function playViewSound(sound: string): Result<void, string> {
	const d = desktop;
	if (d === null) {
		return Result.err("playSound: no window is open to play from");
	}
	if (sound == "") {
		return Result.err("playSound: name a sound file");
	}
	const path = sound.startsWith("/")
		? sound
		: `${dirname(configPath())}/${sound}`;
	if (!exists(path)) {
		return Result.err(`playSound: ${path} does not exist`);
	}
	return d.playSound(path);
}

// The system's chooser blocks the window until it closes, so it opens after the
// view's own turn: what the view drew before asking is already on screen.
export async function pickViewFolder(
	prompt: string,
): Promise<Result<string | null, string>> {
	const d = desktop;
	if (d === null) {
		return Result.err("pickFolder: no window is open to ask in");
	}
	await sleepAsync(0);
	return Result.ok(d.pickFolder(prompt));
}

test "a view holds the window title and the Dock badge until it gives them back, and a badge is a count" {
	const shown: string[] = [];
	assert !setViewTitle("x").ok;
	useDesktop({
		showTitle: (title: string): void => {
			shown.push(`title ${title}`);
		},
		restoreTitle: (): void => {
			shown.push("title restored");
		},
		showBadge: (count: int32): void => {
			shown.push(`badge ${count}`);
		},
		restoreBadge: (): void => {
			shown.push("badge restored");
		},
		playSound: (path: string): Result<void, string> => {
			shown.push(`sound ${path}`);
			return Result.ok(null);
		},
		pickFolder: (prompt: string): string | null => null,
	});
	assert setViewTitle("agents 3").ok && viewHoldsTitle();
	assert setViewTitle(null).ok && !viewHoldsTitle();
	assert setViewBadge("4").ok && viewHoldsBadge();
	const word = setViewBadge("four");
	assert !word.ok && word.error.includes("not one"), word.ok
		? "shown"
		: word.error;
	assert setViewBadge(null).ok && !viewHoldsBadge();
	const missing = playViewSound("/no/such/haro/sound.mp3");
	assert !missing.ok && missing.error.includes("does not exist"), missing.ok
		? "played"
		: missing.error;
	assert shown.join("|") ==
		"title agents 3|title restored|badge 4|badge restored", shown.join("|");
	useDesktop(null);
}
