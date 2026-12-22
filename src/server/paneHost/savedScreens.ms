import { ensureDir, readFileBytes, remove, writeFileBytes } from "std/fs";
import { Seed } from "../../pty/remote";
import { CellRect, PaneId } from "../../workspace/tree";
import { PaneHost } from "./state";

function screenPath(this h: PaneHost, id: PaneId): string {
	return `${h.screens}/${id as int32}.bin`;
}

export function saveScreen(
	this h: PaneHost,
	id: PaneId,
	bytes: Vec<uint8>,
): void {
	if (h.screens == "" || !ensureDir(h.screens).ok) { return; }
	const wrote = writeFileBytes(h.screenPath(id), bytes);
	if (!wrote.ok) {
		h.sink.failed(
			id,
			`its screen was not saved for the next server: ${wrote.error.toString()}`,
		);
	}
}

// Read once: a screen saved before a crash is older than what the holder ran
// since.
export function savedScreen(
	this h: PaneHost,
	id: PaneId,
	handover: boolean,
	rect: CellRect,
): Seed | null {
	if (h.screens == "") { return null; }
	const path = h.screenPath(id);
	const read = readFileBytes(path);
	const _removed = remove(path);
	if (!handover || !read.ok) { return null; }
	return {
		native: true,
		cols: rect.cols,
		rows: rect.rows,
		bytes: [...read.value],
	};
}
