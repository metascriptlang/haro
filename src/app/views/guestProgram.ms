import { dirname } from "std/fs/path";
import { System } from "msc/utils/system";
import {
	GuestProgram,
	callGuest,
	loadSavedGuest,
	openGuest,
	saveGuest,
} from "../../../../neon/src/platform/raiser/native";
import { diagnosticText } from "../../config/evaluate";
import { checkLayout } from "../../surface/viewLayout";
import { machineRoutines } from "./machineRoutines";
import { surfaceRoutines } from "./surfaceRoutines";
import { ViewRegistry, ViewSources } from "./userViews";

// The config's folder is the guest's project and holds its entry, so views.ms
// and what it imports reload as the program's own modules: one outside the
// entry's folder is a library chunk, which a reload refuses until a restart.
// Refresh comes from openGuest's option, so the person's build.ms stays as they
// keep it.
export function openViews(
	s: ViewSources,
	system: System | null = null,
): Result<GuestProgram, string> {
	return openGuest({
		projectRoot: dirname(s.file),
		runtimeRoot: s.metascript,
		system,
		routines: [...machineRoutines(), ...surfaceRoutines()],
		refresh: true,
		neonRoot: s.neon,
	});
}

export function saveViews(
	compiler: GuestProgram,
	entry: string,
): Result<Uint8Array, string> {
	const saved = saveGuest(compiler, entry);
	if (!saved.ok) {
		return Result.err(diagnosticText(saved.error));
	}
	return Result.ok(saved.value);
}

export function loadViews(
	p: GuestProgram,
	saved: Uint8Array,
): Result<void, string> {
	const loaded = loadSavedGuest(p, saved);
	if (!loaded.ok) {
		return Result.err(diagnosticText(loaded.error));
	}
	return Result.ok(null);
}

export function registryOf(p: GuestProgram): Result<ViewRegistry, string> {
	const listed = try callGuest(p, "overridden", []);
	const registry = try JSON.parse<ViewRegistry>(listed.text());
	if (registry.layout !== null) {
		try checkLayout(registry.layout, registry.names);
	}
	return Result.ok(registry);
}
