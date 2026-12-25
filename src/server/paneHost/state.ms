import { Shell, closed } from "../../controller/shell";
import { ContextWatch, create } from "../../controller/context";
import { NativePty } from "../../pty/pty";
import { Seed } from "../../pty/remote";
import { CellRect, PaneId } from "../../workspace/tree";
import { Greeting, HolderLink, endHeldTerm, resizeHeld } from "../holderLink";

export interface HostLaunch {
	command: string;
	shellScripts: string | null;
	startIn: string | null;
	originCwd: boolean;
}

export interface PaneSink {
	output: (
		pane: PaneId,
		seq: int64,
		bytes: Readonly<Span<uint8>>,
		readAt: float64,
	) => void;
	exit: (pane: PaneId, code: int32) => void;
	failed: (pane: PaneId, failure: string) => void;
	room: (pane: PaneId) => boolean;
	changed: () => void;
	replaced: (pane: PaneId) => void;
}

export interface HostedPane {
	id: PaneId;
	shell: Shell;
	native: NativePty | null;
	draining: boolean;
	again: boolean;
	held: boolean;
	context: ContextWatch;
	fed: uint64;
	ended: boolean;
	link: HolderLink | null;
}

export type HolderStart = () => Promise<Result<HolderLink, string>>;

export interface PaneHost {
	launch: HostLaunch;
	sink: PaneSink;
	focused: PaneId | null;
	panes: HostedPane[];
	startHolder: HolderStart | null;
	link: HolderLink | null;
	links: HolderLink[];
	expected: Greeting[];
	linking: Promise<Result<HolderLink, string>> | null;
	starting: PaneId[];
	cancelled: PaneId[];
	screens: string;
	relinkedAt: Map<string, float64>;
	recoveries: Promise<void>[];
	disconnected: Map<string, string>;
	settled: boolean;
	stopping: boolean;
}

// With `startHolder` every program runs in a holder, started before the first
// one needs it. `screens` is where a handover leaves each pane's exact screen
// for the next server.
export function open(
	this typeof PaneHost,
	launch: HostLaunch,
	sink: PaneSink,
	startHolder: HolderStart | null = null,
	screens: string = "",
): PaneHost {
	return {
		launch: launch,
		sink: sink,
		focused: null,
		panes: [],
		startHolder: startHolder,
		link: null,
		links: [],
		expected: [],
		linking: null,
		starting: [],
		cancelled: [],
		screens: screens,
		relinkedAt: new Map(),
		recoveries: [],
		disconnected: new Map(),
		settled: false,
		stopping: false,
	};
}

export function shellFor(
	this h: PaneHost,
	id: PaneId,
	cwd: string | null,
	inHolder: boolean,
	saved: Seed | null = null,
): Shell {
	return new Shell(
		{
			command: h.launch.command,
			cwd: cwd,
			recording: null,
			shellScripts: h.launch.shellScripts,
			paneId: id as int32,
		},
		true,
		saved,
		inHolder,
	);
}

export function paneOn(
	id: PaneId,
	shell: Shell,
	link: HolderLink | null,
	native: NativePty | null = null,
): HostedPane {
	return {
		id: id,
		shell: shell,
		native: native,
		draining: false,
		again: false,
		held: false,
		context: ContextWatch.create(id),
		fed: 0,
		ended: false,
		link: link,
	};
}

// Its program runs in a holder that has not answered this server yet.
export function standsIn(this pane: HostedPane): boolean {
	const link = pane.link;
	return link !== null && link.welcome === null;
}

export function paneOf(this h: PaneHost, id: PaneId): HostedPane | null {
	for (const pane of h.panes) {
		if (pane.id == id) { return pane; }
	}
	return null;
}

export function resize(
	this h: PaneHost,
	id: PaneId,
	cols: int32,
	rows: int32,
): void {
	const pane = h.paneOf(id);
	if (pane === null) { return; }
	pane.shell.fit(cols, rows, 0, 0);
	pane.shell.settleSize();
	pane.link?.resizeHeld(id as uint32, {
		cols: cols,
		rows: rows,
		cellWidth: 0,
		cellHeight: 0,
	});
}

export async function stop(this h: PaneHost, id: PaneId): Promise<void> {
	const pane = h.paneOf(id);
	if (pane === null) {
		if (h.starting.includes(id)) { h.cancelled.push(id); }
		return;
	}
	h.panes = h.panes.filter((p: HostedPane): boolean => !(p.id == id));
	pane.link?.endHeldTerm(id as uint32);
	await closed(pane.shell);
}

export async function closeAll(this h: PaneHost): Promise<void> {
	const all = h.panes;
	h.panes = [];
	for (const pane of all) { await closed(pane.shell); }
}
