import { Where, label } from "../../controller/io";
import { TermError } from "../../controller/term";
import {
	exitCode,
	readsUnseen as nativeReadsUnseen,
	write as writeNative,
} from "../../pty/pty";
import { PtyError } from "../../pty/transport";
import { PaneId } from "../../workspace/tree";
import { input } from "../holderLink";
import { ScreenFormat } from "../protocol";
import { PaneHost, paneOf, standsIn } from "./state";

export enum PaneHostError {
	UnknownPane,
	SnapshotUnavailable,
	SnapshotTooLarge,
}

export struct Shot {
	format: ScreenFormat;
	bytes: Vec<uint8>;
	seq: int64;
}

export function write(
	this h: PaneHost,
	id: PaneId,
	bytes: Vec<uint8>,
): boolean {
	const pane = h.paneOf(id);
	if (pane === null) { return false; }
	if (pane.standsIn()) { return true; }
	const link = pane.link;
	if (link !== null) {
		if (!link.input(id as uint32, bytes)) {
			h.sink.failed(id, `${Where.Text.label()}: ${TermError.WriteFailed}`);
		}
		return true;
	}
	const native = pane.native;
	if (native === null) {
		pane.shell.write(bytes);
		return true;
	}
	const wrote = native.writeNative(bytes);
	if (!wrote.ok && native.exitCode() === null) {
		const error =
			wrote.error == PtyError.Backlogged
				? TermError.InputBacklogged
				: TermError.WriteFailed;
		h.sink.failed(id, `${Where.Text.label()}: ${error}`);
	}
	return true;
}

export function readsUnseen(this h: PaneHost, id: PaneId): boolean {
	const native = h.paneOf(id)?.native ?? null;
	return native !== null && native.nativeReadsUnseen();
}

export async function pwd(
	this h: PaneHost,
	id: PaneId,
): Promise<string | null> {
	const pane = h.paneOf(id);
	if (pane === null) { return null; }
	return await pane.shell.pwd();
}

export async function title(
	this h: PaneHost,
	id: PaneId,
): Promise<string | null> {
	const pane = h.paneOf(id);
	if (pane === null) { return null; }
	return await pane.shell.title();
}

export async function snapshot(
	this h: PaneHost,
	id: PaneId,
	wanted: ScreenFormat,
	limit: int32,
): Promise<Result<Shot, PaneHostError>> {
	const pane = h.paneOf(id);
	if (pane === null) { return Result.err(PaneHostError.UnknownPane); }
	if (wanted == ScreenFormat.Native) {
		const native = await pane.shell.snapshot(true);
		if (native !== null && native.bytes.length <= limit) {
			return Result.ok({
				format: ScreenFormat.Native,
				bytes: native.bytes,
				seq: native.seq,
			});
		}
	}
	const replayed = await pane.shell.snapshot(false);
	if (replayed === null) {
		return Result.err(PaneHostError.SnapshotUnavailable);
	}
	if (replayed.bytes.length > limit) {
		return Result.err(PaneHostError.SnapshotTooLarge);
	}
	return Result.ok({
		format: ScreenFormat.VtBytes,
		bytes: replayed.bytes,
		seq: replayed.seq,
	});
}
