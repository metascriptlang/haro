import { onSettled } from "../../../../neon/src/core/effect";
import { Cleanup } from "../../../../neon/src/core/types";
import {
	OptionAsAlt as OptionSides,
	setOptionAsAlt,
} from "../../../../neon/src/platform/ion/window";
import { Config } from "../../config/config";
import { OptionAsAlt } from "../../keys/keys";
import {
	ConfigChange,
	ConfigOutcome,
} from "../components/features/terminal/paneModel";
import { reloadNow, watchConfig } from "../configWatch";
import { familyList } from "../fonts";
import { reload, reloadSettled } from "../views/reload";
import { HaroApp } from "./haroApp";
import { fail, note } from "./report";

function sidesOf(option: OptionAsAlt): OptionSides {
	return match (option) {
		OptionAsAlt.Left => "left",
		OptionAsAlt.Right => "right",
		OptionAsAlt.Both => "both",
		OptionAsAlt.Neither => "neither",
	};
}

export function useOptionAsAlt(config: Config): void {
	setOptionAsAlt(sidesOf(config.optionAsAlt));
}

export function reloadConfig(app: HaroApp): void {
	const apply = app.applyConfig;
	if (apply === null) {
		fail("reload config: the window does not take a config yet");
	}
	app.config.reloadNow(apply);
}

export function followConfig(
	app: HaroApp,
	handler: (change: ConfigChange) => void,
): void {
	const refused = (error: string): void => {
		handler({ outcome: ConfigOutcome.Refused, error });
	};
	const viewsRefused = (error: string): void => {
		note(`views.ms: ${error}`);
		refused(`views.ms: ${error}`);
	};
	const viewsReloaded = (reloaded: Result<string[], string>): void => {
		if (!reloaded.ok) {
			viewsRefused(reloaded.error);
		} else if (reloaded.value.length > 0) {
			note(`views.ms shows ${reloaded.value.join(", ")}`);
		}
	};
	app.views.onError = viewsRefused;
	const firstError = app.config.error;
	if (firstError != "") {
		onSettled((): Cleanup | null => {
			refused(firstError);
			return null;
		});
	}
	app.views.reloadSettled(viewsReloaded);
	const apply = (config: Config | null, error: string): void => {
		viewsReloaded(app.views.reload());
		if (config === null) {
			refused(error);
			return;
		}
		useOptionAsAlt(config);
		handler({
			outcome: ConfigOutcome.Loaded,
			config,
			family: familyList(app.config.loaded.faces).join(", "),
			error,
		});
	};
	app.applyConfig = apply;
	const _watching = app.config.watchConfig(apply);
}
