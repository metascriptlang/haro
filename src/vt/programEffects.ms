import {
	GhosttyProgramStatusState,
	GhosttySemanticPromptKind,
	GhosttySemanticPromptPromptKind,
	GhosttyTerminal,
	GhosttyTerminalProgramStatus,
	GhosttyTerminalSemanticPrompt,
	size_t,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import { anchorCursor } from "./anchors";
import { effectsAt } from "./effectState";
import {
	ProgramNeed,
	ProgramState,
	clear,
	refuse,
	replace,
} from "./programStatus";
import { ShellStep } from "./vtEvents";
import { boundedText } from "./wellFormed";

const FIELD_BYTES = 4096;

@exportName("haroVtProgramStatus")
export function programStatus(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	report: Readonly<Ptr<GhosttyTerminalProgramStatus>>,
): void {
	const e = effectsAt(effects);
	e.events.metadataChanged = true;
	if (report.size < (sizeof GhosttyTerminalProgramStatus as size_t)) {
		e.programs.refuse("OSC 7501: incomplete native report");
		return;
	}
	if (report.id.len > FIELD_BYTES || report.app.len > FIELD_BYTES ||
		report.title.len > FIELD_BYTES || report.message.len > FIELD_BYTES) {
		e.programs.refuse(`OSC 7501: field exceeds ${FIELD_BYTES} bytes`);
		return;
	}
	const id = boundedText(report.id, FIELD_BYTES);
	if (report.state ==
		GhosttyProgramStatusState.GHOSTTY_PROGRAM_STATUS_STATE_CLEAR) {
		e.programs.clear(id);
		return;
	}
	const state = report.state as int32;
	const need = report.kind as int32;
	if (state < 0 || state > (ProgramState.Error as int32) ||
		need < 0 || need > (ProgramNeed.Auth as int32)) {
		e.programs.refuse(`OSC 7501: unknown native state/kind ${state}/${need}`);
		return;
	}
	e.programs.replace({
		id: id, state: state as ProgramState,
		need: need as ProgramNeed,
		progress: report.progress as int32,
		app: boundedText(report.app, FIELD_BYTES),
		title: boundedText(report.title, FIELD_BYTES),
		message: boundedText(report.message, FIELD_BYTES),
	});
}

@exportName("haroVtSemanticPrompt")
function semanticPrompt(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	event: Readonly<Ptr<GhosttyTerminalSemanticPrompt>>,
): void {
	const e = effectsAt(effects);
	const primary =
		GhosttySemanticPromptPromptKind.GHOSTTY_SEMANTIC_PROMPT_PROMPT_PRIMARY;
	match (event.kind) {
		GhosttySemanticPromptKind.GHOSTTY_SEMANTIC_PROMPT_PROMPT_START => {
			if (event.prompt_kind != primary) { return; }
			e.programs.settle();
			e.directoryRevision += 1;
			e.events.metadataChanged = true;
			e.running = null;
			const at = e.anchorCursor(terminal);
			e.promptAt = at;
			e.events.shell.push({ step: ShellStep.Prompt, at: at });
		},
		GhosttySemanticPromptKind.GHOSTTY_SEMANTIC_PROMPT_OUTPUT_START => {
			e.running = {
				command: boundedText(event.command, FIELD_BYTES),
				startedMs: performance.now(),
				prompt: e.promptAt,
				output: e.anchorCursor(terminal),
			};
			e.promptAt = null;
		},
		GhosttySemanticPromptKind.GHOSTTY_SEMANTIC_PROMPT_COMMAND_END => {
			const running = e.running;
			const prompt = running === null ? e.promptAt : running.prompt;
			e.running = null;
			e.promptAt = null;
			e.events.shell.push({
				step: ShellStep.CommandDone,
				done: {
					exitCode: event.has_exit_code ? event.exit_code : null,
					command: running?.command ?? "",
					durationMs:
						running === null ? null : performance.now() - running.startedMs,
					prompt: prompt,
					output: running === null ? null : running.output,
					end: e.anchorCursor(terminal),
				},
			});
		},
		_ => {},
	}
}
