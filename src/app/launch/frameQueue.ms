import { requestFrame } from "../../../../neon/src/animation/frame";
import { Pace, Slot, applied, asksFrame, start, ticked } from "../pace";

export class FrameQueue {
	readonly pace: Pace = Pace.start();
	private waiting: Vec<() => void> = [];

	schedule(run: () => void): void {
		match (this.pace.asksFrame()) {
			Slot.Now => {
				this.runNow([run]);
			},
			Slot.Tick | Slot.Taken => {
				this.waiting.push(run);
			},
		};
	}

	private runNow(runs: Vec<() => void>): void {
		this.pace.applied();
		const _id = requestFrame((time: number): void => {
			if (!this.pace.ticked()) {
				return;
			}
			const next = this.waiting;
			this.waiting = [];
			this.runNow(next);
		});
		for (const run of runs) {
			run();
		}
	}
}
