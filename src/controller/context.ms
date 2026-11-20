import { homeDir } from "std/os";
import { Shell, localCwd } from "./shell";
import { Checkout, checkoutOf } from "./checkout";
import { PaneId } from "../workspace/tree";
import { PaneContext, empty, folderName } from "../workspace/paneContext";

export interface ContextWatch {
	value: PaneContext;
	checkout: Checkout;
	revision: uint64;
	directoryRevision: uint64;
	loaded: boolean;
	running: boolean;
	again: boolean;
}

export function create(this typeof ContextWatch, pane: PaneId): ContextWatch {
	return {
		value: PaneContext.empty(pane),
		checkout: { root: "", repo: "", branch: "", error: "" },
		revision: 0, directoryRevision: 0, loaded: false,
		running: false, again: false,
	};
}

async function read(shell: Shell, watch: ContextWatch): Promise<boolean> {
	const snapshot = await shell.programStatus();
	const cwd = (await localCwd(shell)) ?? "";
	if (watch.loaded && snapshot.revision == watch.revision &&
		snapshot.directoryRevision == watch.directoryRevision &&
		cwd == watch.value.cwd) {
		return false;
	}
	const start = await shell.startedIn();
	if (!watch.loaded || cwd != watch.value.cwd ||
		snapshot.directoryRevision != watch.directoryRevision) {
		watch.checkout = await checkoutOf(cwd == "" ? start : cwd);
	}
	const checkout = watch.checkout;
	const folder = checkout.root != "" ? checkout.root : cwd != "" ? cwd : start;
	watch.value = {
		pane: watch.value.pane, cwd: cwd, root: checkout.root,
		folder: folderName(folder, homeDir()),
		repo: checkout.repo, branch: checkout.branch,
		programs: [...snapshot.reports],
		error: [snapshot.error, checkout.error]
			.filter((s: string): boolean => s != "").join("\n"),
	};
	watch.revision = snapshot.revision;
	watch.directoryRevision = snapshot.directoryRevision;
	watch.loaded = true;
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
