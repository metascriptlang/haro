import { Config } from "../../../../config/config";
import { Where, settingsOf } from "../../../../controller/io";
import { Action, actionNamed } from "../../../../input/bindings";
import { SelectRequest } from "../../../../select/select";
import { useEffects, wakeCursor } from "../../content/cursor";
import { failed } from "./paneFailures";
import {
	ConfigChange,
	ConfigOutcome,
	HostEvents,
	PaneModel,
	notify,
} from "./paneModel";
import { hosted, refresh } from "./paneRefresh";

const RESTART_NOTICE = "config.ms: command, workingDirectory and " +
	"shellIntegration apply when Haro restarts";

export function perform(this m: PaneModel, action: Action): void {
	m.io.act(action, "");
	m.refresh();
}

export function select(this m: PaneModel, request: SelectRequest): void {
	m.io.select(request);
	m.refresh();
}

export function typeText(this m: PaneModel, text: string): void {
	m.io.act(Action.SendText, text);
	m.refresh();
}

function closeRequested(this m: PaneModel): void {
	m.io.closeWindow();
	m.refresh();
}

function menuClicked(this m: PaneModel, id: string): void {
	const action = actionNamed(id);
	if (action === null) {
		m.failed(Where.Key, `the menu item "${id}" names no action`);
		return;
	}
	match (action) {
		Action.ClosePane => {
			m.io.closeKey();
			m.refresh();
		},
		Action.CloseWindow => { m.hosted(action); },
		Action.IncreaseFontSize |
		Action.DecreaseFontSize |
		Action.ResetFontSize |
		Action.OpenConfig |
		Action.ReloadConfig => {
			m.hosted(action);
			m.refresh();
		},
		_ => { m.perform(action); },
	}
}

function restartNeeded(now: Config, started: Config): boolean {
	return now.command != started.command ||
		now.workingDirectory != started.workingDirectory ||
		now.shellIntegration != started.shellIntegration;
}

function reconfigure(this m: PaneModel, change: ConfigChange): void {
	if (change.outcome === ConfigOutcome.Refused) {
		m.notify(`config.ms: ${change.error}`);
		return;
	}
	const c = change.config;
	const error = change.error;
	m.io.configure(c.settingsOf());
	m.cursor.useEffects(c.cursor);
	const restart = restartNeeded(c, m.started) ? RESTART_NOTICE : "";
	m.notify(error != "" ? `config.ms: ${error}` : restart);
	m.refresh();
}

function woke(this m: PaneModel): void {
	m.cursor.wakeCursor(Date.now() as float64);
	m.refresh();
}

export function connectHost(this m: PaneModel, events: HostEvents): void {
	events.onConfig((change: ConfigChange): void => { m.reconfigure(change); });
	events.onMenu((id: string): void => { m.menuClicked(id); });
	events.onCloseRequest((): void => { m.closeRequested(); });
	events.onWake((): void => {
		m.io.drain();
		m.timing.schedule((): void => { m.woke(); });
	});
}
