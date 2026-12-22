import { SessionSelection } from "../../workspace/session/selection";
import { PaneId } from "../../workspace/tree";
import { create } from "../../workspace/workspace";
import { Decoder, PROTOCOL_VERSION, create as decoder } from "../protocol";
import { Connection } from "../transport";

export enum Sight {
	Skipped,
	Shooting,
	Live,
}

struct HeldFrame {
	seq: int64;
	frame: uint8[];
}

struct PacedOutput {
	pane: PaneId;
	seq: int64;
	bytes: Vec<uint8>;
	readAt: float64;
}

export class PaneView {
	readonly pane: PaneId;
	sight: Sight = Sight.Skipped;
	after: int64 = 0;
	held: Vec<HeldFrame> = [];

	constructor(pane: PaneId) { this.pane = pane; }
}

export class Client {
	readonly selection: SessionSelection = { session: null };
	readonly conn: Connection;
	readonly identity: string;
	decoder: Decoder = Decoder.create();
	greeted: boolean = false;
	version: uint32 = PROTOCOL_VERSION;
	attached: boolean = false;
	vtBuild: string = "";
	cols: int32 = 0;
	rows: int32 = 0;
	views: PaneView[] = [];
	resyncQueued: boolean = false;
	rttMs: float64 = 0;
	remote: boolean = false;
	paced: Vec<PacedOutput> = [];
	pacing: number | null = null;
	pausing: boolean = false;

	constructor(conn: Connection, identity: string) {
		this.conn = conn;
		this.identity = identity;
	}
}

export function viewOf(this c: Client, pane: PaneId): PaneView | null {
	for (const v of c.views) {
		if (v.pane == pane) { return v; }
	}
	return null;
}

export function viewFor(this c: Client, pane: PaneId): PaneView {
	const found = c.viewOf(pane);
	if (found !== null) { return found; }
	const made = new PaneView(pane);
	c.views.push(made);
	return made;
}

export function live(this c: Client, pane: PaneId): boolean {
	const v = c.viewOf(pane);
	return v === null ? c.attached : v.sight == Sight.Live;
}

export function skipping(this c: Client): boolean {
	return c.views.some((v: PaneView): boolean => v.sight == Sight.Skipped);
}
