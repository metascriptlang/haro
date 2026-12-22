import { homeDir } from "std/os";
import { Shell, localCwd } from "./shell";
import { Checkout, checkoutOf, trackingOf } from "./checkout";
import { PaneId } from "../workspace/tree";
import {
	PaneContext, bounded, empty, folderName,
} from "../workspace/paneContext";

export interface ContextWatch {
	value: PaneContext;
	checkout: Checkout;
	revision: uint64;
	directoryRevision: uint64;
	loaded: boolean;
	syncing: boolean;
	syncError: string;
	running: boolean;
	again: boolean;
}

export function create(this typeof ContextWatch, pane: PaneId): ContextWatch {
	return {
		value: PaneContext.empty(pane),
		checkout: { root: "", repo: "", branch: "", upstream: "", ahead: 0, behind: 0, error: "" },
		revision: 0, directoryRevision: 0, loaded: false, syncing: false, syncError: "",
		running: false, again: false,
	};
}

function sameWords(a: string[], b: string[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

async function read(shell: Shell, watch: ContextWatch): Promise<boolean> {
	const snapshot = await shell.programStatus();
	const cwd = (await localCwd(shell)) ?? "";
	const foreground = bounded(await shell.foreground());
	if (watch.loaded && snapshot.revision == watch.revision &&
		snapshot.directoryRevision == watch.directoryRevision &&
		cwd == watch.value.cwd &&
		sameWords(foreground, watch.value.foreground)) {
		return false;
	}
	const start = await shell.startedIn();
	if (!watch.loaded || cwd != watch.value.cwd ||
		snapshot.directoryRevision != watch.directoryRevision) {
		watch.checkout = await checkoutOf(cwd == "" ? start : cwd);
	} else if (watch.checkout.branch != "") {
		const tracked = await trackingOf(watch.checkout.root, watch.checkout.branch);
		watch.checkout = {
			...watch.checkout,
			upstream: tracked.upstream, ahead: tracked.ahead, behind: tracked.behind,
		};
	}
	const checkout = watch.checkout;
	const folder = checkout.root != "" ? checkout.root : cwd != "" ? cwd : start;
	watch.value = {
		pane: watch.value.pane, cwd: cwd, root: checkout.root,
		folder: folderName(folder, homeDir()),
		repo: checkout.repo, branch: checkout.branch,
		upstream: checkout.upstream, ahead: checkout.ahead, behind: checkout.behind,
		syncing: watch.syncing,
		programs: [...snapshot.reports],
		turns: snapshot.turns, seen: watch.value.seen,
		foreground: foreground,
		error: [snapshot.error, checkout.error, watch.syncError]
			.filter((s: string): boolean => s != "").join("\n"),
		resumes: watch.value.resumes,
	};
	watch.revision = snapshot.revision;
	watch.directoryRevision = snapshot.directoryRevision;
	watch.loaded = true;
	return true;
}

export function recall(this watch: ContextWatch, kept: PaneContext): void {
	if (watch.loaded) { return; }
	watch.value = {
		...watch.value,
		cwd: kept.cwd, root: kept.root, folder: kept.folder,
		repo: kept.repo, branch: kept.branch, upstream: kept.upstream,
		ahead: kept.ahead, behind: kept.behind,
	};
}

export function looked(this watch: ContextWatch, turns: uint64): boolean {
	const seen = Math.min(turns, watch.value.turns);
	if (seen <= watch.value.seen) { return false; }
	watch.value.seen = seen;
	return true;
}

export async function refresh(
	shell: Shell,
	watch: ContextWatch,
): Promise<boolean> {
	if (watch.running) {
		watch.again = true;
		return false;
	}
	watch.running = true;
	let changed = false;
	try {
		do {
			watch.again = false;
			changed = (await read(shell, watch)) || changed;
		} while (watch.again);
		return changed;
	} finally {
		watch.running = false;
	}
}

test "a look marks the ended turns seen, never more than have ended" {
	const watch = ContextWatch.create(1 as PaneId);
	watch.value.turns = 2;
	assert watch.looked(1);
	assert watch.value.seen == 1;
	assert !watch.looked(1);
	assert watch.looked(9);
	assert watch.value.seen == 2;
	assert !watch.looked(0);
	assert watch.value.seen == 2;
}
