import { dirname } from "std/fs/path";
import { ProjectOverlay, applyProjectConfig } from "msc/compiler/options";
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
// Refresh comes from a host overlay, so the person's build.ms stays as they keep
// it. Neon's openGuest takes no overlay yet
// (.inbox/neon/2026-11-24-haro-guest-views-need-live-props-and-callback-props.md),
// so the overlay is applied to the interpreter openGuest made, as openGuest
// applies the project's own config.
export function openViews(
	s: ViewSources,
	system: System | null = null,
): Result<GuestProgram, string> {
	const project = dirname(s.file);
	const p = try openGuest({
		projectRoot: project,
		runtimeRoot: s.metascript,
		system,
		routines: [...machineRoutines(), ...surfaceRoutines()],
	});
	const overlay: ProjectOverlay = {
		defines: { keys: ["refresh"], values: ["true"] },
		modulePasses: [
			{ from: `${s.neon}/src/converters`, modulePass: "refreshPass" },
		],
	};
	const _config = try applyProjectConfig(p.interp.opts, project, overlay);
	return Result.ok(p);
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
