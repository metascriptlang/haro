import { exists } from "std/fs";
import { dropPendingWork } from "msc/embed/index";
import { onSettled } from "../../../../neon/src/core/effect";
import { Cleanup } from "../../../../neon/src/core/types";
import {
	GuestProgram,
	closeGuest,
	refreshSavedGuest,
	reloadSavedGuest,
} from "../../../../neon/src/platform/raiser/native";
import { packagesBeside } from "../../config/packages";
import { writeEntry } from "./guestEntry";
import { loadViews, openViews, registryOf, saveViews } from "./guestProgram";
import { closeInboxes } from "./inbox";
import { serve, unserve } from "./serving";
import { UserViews } from "./userViews";

export function close(this v: UserViews): void {
	v.showNone();
	closeInboxes();
	for (const p of [v.compiler, v.runner, v.checker]) {
		if (p !== null) {
			closeGuest(p);
		}
	}
	v.compiler = null;
	v.runner = null;
	v.checker = null;
	v.loaded = false;
	unserve(v);
}

function compilerOf(v: UserViews): Result<GuestProgram, string> {
	const open = v.compiler;
	if (open !== null) {
		return Result.ok(open);
	}
	serve(v);
	const compiler = try openViews(v.sources);
	v.compiler = compiler;
	return Result.ok(compiler);
}

function runnerOf(v: UserViews): Result<GuestProgram, string> {
	const open = v.runner;
	if (open !== null) {
		return Result.ok(open);
	}
	const runner = try openViews(v.sources);
	runner.onError = (message: string): void => {
		v.onError(message);
	};
	v.runner = runner;
	return Result.ok(runner);
}

// The guest that runs a save before the running views are touched. It stays open
// from one save to the next, and what it cannot reload loads in a new one.
function checked(v: UserViews, saved: Uint8Array): Result<GuestProgram, string> {
	const open = v.checker;
	if (open !== null) {
		if (reloadSavedGuest(open, saved).ok) {
			return Result.ok(open);
		}
		v.checker = null;
		closeGuest(open);
	}
	const fresh = try openViews(v.sources);
	const loaded = loadViews(fresh, saved);
	if (!loaded.ok) {
		closeGuest(fresh);
		return Result.err(loaded.error);
	}
	v.checker = fresh;
	return Result.ok(fresh);
}

// An edit the in-place refresh refuses (a changed class layout) reloads fresh,
// and one that drops a view moves to the program that checked it.
function replaceRunning(
	v: UserViews,
	runner: GuestProgram,
	candidate: GuestProgram,
	saved: Uint8Array,
	names: string[],
): Result<void, string> {
	if (refreshSavedGuest(runner, saved).ok) {
		return Result.ok(null);
	}
	if (v.names().some((name) => !names.includes(name))) {
		candidate.onError = runner.onError;
		v.runner = candidate;
		v.checker = null;
		closeGuest(runner);
		return Result.ok(null);
	}
	if (reloadSavedGuest(runner, saved).ok) {
		return Result.ok(null);
	}
	return loadViews(runner, saved);
}

// Builds views.ms beside the config and swaps it into the running guest in
// place, so a mounted view keeps its signals. A build that fails leaves the last
// good views running and returns why.
export function reload(this v: UserViews): Result<string[], string> {
	const s = v.sources;
	if (!exists(s.file)) {
		v.close();
		return Result.ok([]);
	}
	if (!exists(`${s.neon}/src/platform/raiser/guest.ms`)) {
		return Result.err(
			`views.ms needs Neon's sources at ${s.neon}, ` +
				"which this build does not carry",
		);
	}
	try packagesBeside(s.file, s.api);
	const entry = try writeEntry(s);
	const compiler = try compilerOf(v);
	const runner = try runnerOf(v);
	const saved = try saveViews(compiler, entry);
	v.loadingViews = true;
	try {
		let candidate = runner;
		if (v.loaded) {
			candidate = try checked(v, saved);
		} else {
			try loadViews(runner, saved);
		}
		const registry = try registryOf(candidate);
		if (v.loaded) {
			try replaceRunning(v, runner, candidate, saved, registry.names);
		}
		v.loadingViews = false;
		v.loaded = true;
		v.show(registry);
		return Result.ok(registry.names);
	} finally {
		v.loadingViews = false;
		const checker = v.checker;
		if (checker !== null) {
			dropPendingWork(checker.interp);
		}
	}
}

// A load writes the names signal, so one asked for from a component body waits
// until the body has settled.
export function reloadSettled(
	this v: UserViews,
	done: (loaded: Result<string[], string>) => void,
): void {
	onSettled((): Cleanup | null => {
		done(v.reload());
		return null;
	});
}
