import { HaroSurface } from "../../surface/surface";
import { UserViews } from "./userViews";

let serving: UserViews | null = null;

export function serve(v: UserViews): void {
	const other = serving;
	if (other !== null && other !== v) {
		throw new Error(
			"internal: two views.ms guests share one process's haro routines",
		);
	}
	serving = v;
}

export function unserve(v: UserViews): void {
	if (serving === v) {
		serving = null;
	}
}

export function servedSurface(): HaroSurface {
	const v = serving;
	if (v === null) {
		throw new Error(
			"internal: a views.ms view reads the window while no views.ms is open",
		);
	}
	const h = v.surface;
	if (h === null) {
		throw new Error(
			"internal: a views.ms view reads the window " +
				"before the window gave its surface",
		);
	}
	return h;
}

export function servedGeneration(): int32 {
	const runner = serving?.runner ?? null;
	if (runner === null) {
		throw new Error(
			"internal: a views.ms view opens its command inbox " +
				"while no views.ms is open",
		);
	}
	return runner.generation;
}

export function overlayOwner(call: string): UserViews {
	const v = serving;
	if (v === null) {
		throw new Error(`haro ${call}: no views guest is active`);
	}
	if (v.loadingViews) {
		throw new Error(
			`haro ${call}: cannot change overlays while loading views.ms`,
		);
	}
	return v;
}
