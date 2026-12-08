import { isDir } from "std/fs";
import { Shell, closed, localCwd, opened } from "../controller/shell";
import { Drained, Where, label } from "../controller/io";
import { TermError } from "../controller/term";
import { NativePty, exitCode, readsUnseen as nativeReadsUnseen, wait, write as writeNative } from "../pty/pty";
import { PtyError } from "../pty/transport";
import { CellRect, PaneId } from "../workspace/tree";
import { EventKind, WorkspaceEvent } from "../workspace/workspace";
import { ScreenFormat } from "./protocol";
import { ContextWatch, create, looked, refresh } from "../controller/context";
import { syncCheckout } from "../controller/checkout";
import { PaneContext, copied } from "../workspace/paneContext";

export interface HostLaunch {
	command: string;
	shellScripts: string | null;
	startIn: string | null;
	originCwd: boolean;
}

export interface PaneSink {
	output: (pane: PaneId, seq: int64, bytes: Readonly<Span<uint8>>, readAt: float64) => void;
	exit: (pane: PaneId, code: int32) => void;
	failed: (pane: PaneId, failure: string) => void;
	room: (pane: PaneId) => boolean;
	changed: () => void;
}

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

export interface HostedPane {
	id: PaneId;
	shell: Shell;
	native: NativePty | null;
	draining: boolean;
	again: boolean;
	held: boolean;
	context: ContextWatch;
}

export interface PaneHost {
	launch: HostLaunch;
	sink: PaneSink;
	focused: PaneId | null;
	panes: HostedPane[];
}

export function open(this typeof PaneHost, launch: HostLaunch, sink: PaneSink): PaneHost {
	return { launch: launch, sink: sink, focused: null, panes: [] };
}

export function paneOf(this h: PaneHost, id: PaneId): HostedPane | null {
	for (const pane of h.panes) {
		if (pane.id == id) { return pane; }
	}
	return null;
}

async function cwdFor(this h: PaneHost, origin: PaneId | null): Promise<string | null> {
	const start = h.launch.startIn;
	if (!h.launch.originCwd || origin === null) { return start; }
	const from = h.paneOf(origin);
	if (from === null) { return start; }
	return (await localCwd(from.shell)) ?? start;
}

function deliver(this h: PaneHost, id: PaneId, drained: Drained): TermError | null {
	let refused: TermError | null = null;
	for (const f of drained.failures) {
		if (!f.started && refused === null) { refused = f.error; }
		h.sink.failed(id, `${f.where.label()}: ${f.error}`);
	}
	for (let i = 0; i < drained.output.length; i++) {
		h.sink.output(id, drained.output[i].seq, drained.output[i].bytes, drained.output[i].readAt);
	}
	const exit = drained.exit;
	if (exit !== null) { h.sink.exit(id, exit.code); }
	return refused;
}

async function start(
	this h: PaneHost,
	id: PaneId,
	origin: PaneId | null,
	rect: CellRect,
	kept: string = "",
): Promise<TermError | null> {
	const shell = new Shell({
		command: h.launch.command,
		cwd: kept != "" && isDir(kept) ? kept : await h.cwdFor(origin ?? h.focused),
		recording: null,
		shellScripts: h.launch.shellScripts,
		paneId: id as int32,
	}, true);
	const refused = await opened(shell);
	if (refused !== null) { return refused; }
	shell.fit(rect.cols, rect.rows, 0, 0);
	const first = await shell.output();
	const failed = first === null ? null : h.deliver(id, first);
	if (failed !== null) {
		await closed(shell);
		return failed;
	}
	const native = await shell.nativeId();
	const pane: HostedPane = {
		id: id,
		shell: shell,
		native: native < 0 ? null : { id: native },
		draining: false,
		again: false,
		held: false,
		context: ContextWatch.create(id),
	};
	h.panes.push(pane);
	await h.contextChanged(pane);
	return null;
}

async function stop(this h: PaneHost, id: PaneId): Promise<void> {
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	h.panes = h.panes.filter((p: HostedPane): boolean => !(p.id == id));
	await closed(pane.shell);
}

export function resize(this h: PaneHost, id: PaneId, cols: int32, rows: int32): void {
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	pane.shell.fit(cols, rows, 0, 0);
	pane.shell.settleSize();
}

export async function reopen(this h: PaneHost, id: PaneId, rect: CellRect, kept: string): Promise<TermError | null> {
	await h.stop(id);
	return await h.start(id, null, rect, kept);
}

export async function apply(this h: PaneHost, e: WorkspaceEvent): Promise<TermError | null> {
	if (e.kind == EventKind.PaneOpened) {
		return await h.start(e.pane, e.origin, e.rect);
	}
	if (e.kind == EventKind.PaneResized) {
		h.resize(e.pane, e.rect.cols, e.rect.rows);
	} else if (e.kind == EventKind.PaneClosed) {
		await h.stop(e.pane);
	} else if (e.kind == EventKind.FocusChanged) {
		h.focused = e.pane;
	}
	return null;
}

async function contextChanged(this h: PaneHost, pane: HostedPane): Promise<void> {
	try {
		const changed = await refresh(pane.shell, pane.context);
		if (changed && h.paneOf(pane.id) === pane) { h.sink.changed(); }
	} catch (error) {
		h.sink.failed(pane.id, `metadata: ${error}`);
	}
}

export async function sync(this h: PaneHost, id: PaneId): Promise<string> {
	const pane = h.paneOf(id);
	if (pane === null) { return `pane ${id as int32} does not exist`; }
	const checkout = pane.context.checkout;
	if (checkout.upstream == "") { return `pane ${id as int32} is not on a branch that tracks an upstream`; }
	const sharing = (): HostedPane[] =>
		h.panes.filter((p: HostedPane): boolean => p.context.checkout.root == checkout.root);
	if (sharing().some((p: HostedPane): boolean => p.context.syncing)) { return ""; }
	for (const p of sharing()) {
		p.context.syncing = true;
		p.context.value.syncing = true;
	}
	h.sink.changed();
	const failed = await syncCheckout(checkout.root, checkout.branch);
	for (const p of sharing()) {
		p.context.syncing = false;
		p.context.syncError = failed == "" ? "" : `sync ${checkout.branch}: ${failed}`;
		p.context.loaded = false;
		await h.contextChanged(p);
	}
	return failed;
}

export function looked(this h: PaneHost, id: PaneId, turns: uint64): boolean {
	const pane = h.paneOf(id);
	return pane !== null && pane.context.looked(turns);
}

export function contexts(this h: PaneHost): PaneContext[] {
	return h.panes.map((p: HostedPane): PaneContext => p.context.value.copied());
}

function drain(this h: PaneHost, pane: HostedPane): void {
	if (pane.draining) {
		pane.again = true;
		return;
	}
	pane.again = false;
	pane.held = !h.sink.room(pane.id);
	if (pane.held) { return; }
	pane.draining = true;
	pane.shell.output().then((drained: Drained | null): void => {
		pane.draining = false;
		if (h.paneOf(pane.id) !== pane) { return; }
		if (drained !== null) {
			const _refused = h.deliver(pane.id, drained);
			if (drained.more) { pane.again = true; }
		}
		const _metadata = h.contextChanged(pane);
		if (pane.again) { h.drain(pane); }
	}).catch((e: Error): void => {
		pane.draining = false;
		h.sink.failed(pane.id, `output: ${e}`);
	});
}

export function wake(this h: PaneHost): void {
	for (const pane of h.panes) {
		if (pane.ready()) { h.drain(pane); }
	}
}

function ready(this pane: HostedPane): boolean {
	const native = pane.native;
	if (native === null) { return true; }
	const ready = native.wait(0);
	return !ready.ok || ready.value;
}

export function holding(this h: PaneHost): boolean {
	return h.panes.some((pane: HostedPane): boolean => pane.held);
}

export function release(this h: PaneHost): void {
	for (const pane of h.panes) {
		if (pane.held) { h.drain(pane); }
	}
}

export function write(this h: PaneHost, id: PaneId, bytes: Vec<uint8>): boolean {
	const pane = h.paneOf(id);
	if (pane === null) { return false; }
	const native = pane.native;
	if (native === null) {
		pane.shell.write(bytes);
		return true;
	}
	const wrote = native.writeNative(bytes);
	if (!wrote.ok && native.exitCode() === null) {
		const error = wrote.error == PtyError.Backlogged ? TermError.InputBacklogged : TermError.WriteFailed;
		h.sink.failed(id, `${Where.Text.label()}: ${error}`);
	}
	return true;
}

export function readsUnseen(this h: PaneHost, id: PaneId): boolean {
	const native = h.paneOf(id)?.native ?? null;
	return native !== null && native.nativeReadsUnseen();
}

export async function busy(this h: PaneHost, id: PaneId): Promise<boolean> {
	const pane = h.paneOf(id);
	return pane !== null && (await pane.shell.busy());
}

export async function pwd(this h: PaneHost, id: PaneId): Promise<string | null> {
	const pane = h.paneOf(id);
	if (pane === null) { return null; }
	return await pane.shell.pwd();
}

export async function title(this h: PaneHost, id: PaneId): Promise<string | null> {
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
			return Result.ok({ format: ScreenFormat.Native, bytes: native.bytes, seq: native.seq });
		}
	}
	const replayed = await pane.shell.snapshot(false);
	if (replayed === null) { return Result.err(PaneHostError.SnapshotUnavailable); }
	if (replayed.bytes.length > limit) { return Result.err(PaneHostError.SnapshotTooLarge); }
	return Result.ok({ format: ScreenFormat.VtBytes, bytes: replayed.bytes, seq: replayed.seq });
}

export async function closeAll(this h: PaneHost): Promise<void> {
	const all = h.panes;
	h.panes = [];
	for (const pane of all) { await closed(pane.shell); }
}
