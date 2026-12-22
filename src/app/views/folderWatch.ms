import { FsWatch, closeWatch, nextChanges, watch } from "std/fs/watch";
import { HostPromise, rejectHostPromise } from "msc/embed/index";
import { resolveWith } from "./answers";

const WATCHED_FOLDERS: int32 = 64;

class Watched {
	watch: FsWatch;
	waiting: HostPromise[] = [];
	pumping: boolean = false;

	constructor(watch: FsWatch) {
		this.watch = watch;
	}
}

const watched = new Map<string, Watched>();

function answerAll(waiting: HostPromise[], paths: string[]): void {
	for (const promise of waiting) {
		resolveWith(promise, paths);
	}
}

async function pumpWatch(path: string, w: Watched): Promise<void> {
	w.pumping = true;
	while (w.waiting.length > 0 && watched.get(path) === w) {
		const changes = await nextChanges(w.watch);
		if (watched.get(path) !== w) {
			break;
		}
		const waiting = w.waiting;
		w.waiting = [];
		if (changes.ended) {
			watched.delete(path);
			answerAll(waiting, []);
			break;
		}
		answerAll(
			waiting,
			changes.rescan
				? [path]
				: changes.paths.map((p: string): string =>
						(p.startsWith("/") ? p : `${path}/${p}`),
					),
		);
	}
	w.pumping = false;
}

export function watchFolder(path: string, promise: HostPromise): void {
	let w = watched.get(path) ?? null;
	if (w === null) {
		if (watched.size >= WATCHED_FOLDERS) {
			rejectHostPromise(
				promise,
				`${WATCHED_FOLDERS} folders are watched already; ` +
					`unwatch one before watching ${path}`,
			);
			return;
		}
		const opened = watch(path, true);
		if (!opened.ok) {
			rejectHostPromise(
				promise,
				`${path} cannot be watched: ${opened.error.toString()}`,
			);
			return;
		}
		w = new Watched(opened.value);
		watched.set(path, w);
	}
	w.waiting.push(promise);
	if (!w.pumping) {
		const _pumping = pumpWatch(path, w);
	}
}

export function unwatchFolder(path: string): void {
	const w = watched.get(path) ?? null;
	if (w === null) {
		return;
	}
	watched.delete(path);
	closeWatch(w.watch);
	answerAll(w.waiting, []);
	w.waiting = [];
}
