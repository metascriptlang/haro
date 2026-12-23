import { homeDir } from "std/os";
import { setWindowTitle } from "../../../../neon/src/platform/ion/window";
import {
	loadSound,
	openFolder,
	playSound,
	setBadgeCount,
	soundStatus,
} from "../../../../ion/src/index";
import { useDesktop, viewHoldsBadge, viewHoldsTitle } from "../views/desktop";
import { ASSETS } from "../resources";
import { APP_TITLE, note } from "./report";

// Playing returns before the output device is open.
const DEVICE_OPENS_MS = 1000;
const TURN_SOUND = `${ASSETS}/sounds/turn.wav`;

export function titleOr(title: string): string {
	return title == "" ? APP_TITLE : title;
}

function showBadge(count: int32): void {
	const _shown = setBadgeCount(count);
}

export class WindowMarks {
	private title: string = titleOr("");
	private badge: int32 = 0;
	private sounds: Map<string, int32> = new Map<string, int32>();

	setTitle(title: string, belled: boolean): void {
		this.title = `${belled ? "🔔 " : ""}${titleOr(title)}`;
		if (!viewHoldsTitle()) {
			setWindowTitle(this.title);
		}
	}

	setBadge(count: int32): void {
		this.badge = count;
		if (!viewHoldsBadge()) {
			showBadge(count);
		}
	}

	private play(path: string): Result<void, string> {
		const id = this.sounds.get(path) ?? (try loadSound(path));
		this.sounds.set(path, id);
		const _played = try playSound(id);
		setTimeout((): void => {
			const status = soundStatus(id);
			if (!status.ok) { note(`${path} was not heard: ${status.error}`); }
		}, DEVICE_OPENS_MS);
		return Result.ok(null);
	}

	// The sound for an agent's turn that came back: the person's own file, and
	// Haro's when there is none or it does not play.
	ring(file: string | null): void {
		if (file !== null) {
			const own = this.play(
				file.startsWith("~/") ? `${homeDir()}${file.slice(1)}` : file,
			);
			if (own.ok) { return; }
			note(`agentSoundFile: ${own.error}`);
		}
		const shipped = this.play(TURN_SOUND);
		if (!shipped.ok) { note(`agentSound: ${shipped.error}`); }
	}

	lendToViews(): void {
		useDesktop({
			showTitle: (title: string): void => {
				setWindowTitle(title);
			},
			restoreTitle: (): void => {
				setWindowTitle(this.title);
			},
			showBadge,
			restoreBadge: (): void => {
				showBadge(this.badge);
			},
			playSound: (path: string): Result<void, string> => this.play(path),
			pickFolder: openFolder,
		});
	}
}
