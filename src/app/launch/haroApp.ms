import { dirname } from "std/fs/path";
import { Config } from "../../config/config";
import { configPath } from "../../config/paths";
import { ConfigWatch, forFile } from "../configWatch";
import { API, METASCRIPT, NEON } from "../resources";
import { Stats, empty } from "../stats";
import { UserViews } from "../views/userViews";
import { flagValue } from "./flags";
import { FrameQueue } from "./frameQueue";

export type ApplyConfig = (config: Config | null, error: string) => void;

export interface HaroApp {
	config: ConfigWatch;
	views: UserViews;
	stats: Stats;
	frames: FrameQueue;
	applyConfig: ApplyConfig | null;
}

export function open(this typeof HaroApp): HaroApp {
	const config = ConfigWatch.forFile(flagValue("--config") ?? configPath());
	return {
		config,
		views: new UserViews({
			file: `${dirname(config.file)}/views.ms`,
			api: API,
			neon: NEON,
			metascript: METASCRIPT,
		}),
		stats: Stats.empty(),
		frames: new FrameQueue(),
		applyConfig: null,
	};
}
