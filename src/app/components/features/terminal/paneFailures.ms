import { Failure, Where, label } from "../../../../controller/io";
import { TermError } from "../../../../controller/term";
import { PaneModel, notify } from "./paneModel";

function failureText(error: TermError): string {
	return match (error) {
		TermError.SettingsRefused =>
			"the terminal refused the configured colours or scrollback",
		_ => error.toString(),
	};
}

function ptyRefusal(error: TermError): string | null {
	return match (error) {
		TermError.PtyOpenFailed => "the terminal could not be opened",
		TermError.HolderSilent => "the process that keeps terminals does not answer",
		TermError.PtyOpenTableFull => "too many terminals are open",
		TermError.PtyOpenBlankCommand => "the command is blank",
		TermError.PtyOpenBadEnv => "the environment is malformed",
		TermError.PtyOpenForkFailed => "the process could not be forked",
		TermError.PtyOpenExecFailed => "the command could not be run",
		TermError.PtyOpenThreadFailed =>
			"the terminal's reader thread could not start",
		_ => null,
	};
}

function failedAs(
	this m: PaneModel,
	started: boolean,
	where: Where,
	error: string,
): void {
	const message = `${where.label()}: ${error}`;
	if (!started) {
		m.report.fail(message);
		return;
	}
	const text = "Haro hit an internal error and kept the shell running. " +
		message;
	if (m.notice.text == text) { return; }
	m.report.note(message);
	m.notify(text);
}

export function failed(this m: PaneModel, where: Where, error: string): void {
	m.failedAs(m.shellStarted, where, error);
}

export function reported(this m: PaneModel, f: Failure): void {
	const error = f.error;
	const refusal = f.where == Where.Fit ? ptyRefusal(error) : null;
	if (refusal !== null) {
		m.notify(`the shell did not start (${refusal}): ` +
			"check command in config.ms, or --shell");
		return;
	}
	match (error) {
		TermError.NoSelection => {
			m.report.note(`${m.named}: no selection to adjust`);
		},
		TermError.SelectionOutside => {
			m.report.note(`${m.named}: that cell is outside the screen ` +
				"and its history");
		},
		TermError.InputBacklogged => {
			m.notify("the program has not read the last 16 MB sent to it, " +
				"so this input was dropped");
		},
		_ => { m.failedAs(f.started, f.where, failureText(error)); },
	}
}
