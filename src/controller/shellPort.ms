import { CellInk } from "../grid/lines";
import { Action } from "../input/bindings";
import { KeyEvent } from "../keys/keys";
import { SelectRequest } from "../select/select";
import { Direction } from "../workspace/workspace";
import { Hit } from "./controls";
import { IoFrame, IoPort, Settings } from "./io";
import { MouseButton } from "./mouseButton";
import { Annotation, Decoration, FrameRows } from "./rows";
import { Shell } from "./shell";

function framed(
	shell: Shell,
	done: (got: IoFrame) => void,
	failed: (error: string) => void,
): void {
	shell.frame().then((got: IoFrame | null): void => {
		if (got !== null) { done(got); }
	}).catch((e: Error): void => { failed(`${e}`); });
}

function compressed(
	shell: Shell,
	done: (nextMs: number | null) => void,
	failed: (error: string) => void,
): void {
	shell.compress().then(done).catch((e: Error): void => { failed(`${e}`); });
}

function relit(
	shell: Shell,
	ink: CellInk | null,
	done: (rows: FrameRows) => void,
	failed: (error: string) => void,
): void {
	shell.relight(ink).then(done).catch((e: Error): void => { failed(`${e}`); });
}

export function portOf(shell: Shell): IoPort {
	return {
		configure: (settings: Settings): void => { shell.configure(settings); },
		fit: (
			cols: int32,
			rows: int32,
			cellWidth: int32,
			cellHeight: int32,
		): void => { shell.fit(cols, rows, cellWidth, cellHeight); },
		settleSize: (): void => { shell.settleSize(); },
		drain: (): void => { shell.drain(); },
		key: (k: KeyEvent, time: float64): void => { shell.key(k, time); },
		keyReleased: (k: KeyEvent): void => { shell.keyReleased(k); },
		text: (typed: string, time: float64): void => { shell.text(typed, time); },
		focus: (gained: boolean): void => { shell.focus(gained); },
		press: (button: MouseButton, h: Hit, time: float64): void => {
			shell.press(button, h, time);
		},
		move: (h: Hit, pressed: boolean): void => { shell.move(h, pressed); },
		release: (button: MouseButton, h: Hit): void => {
			shell.release(button, h);
		},
		wheel: (notches: float64, h: Hit): void => { shell.wheel(notches, h); },
		autoscroll: (): void => { shell.autoscroll(); },
		act: (action: Action, text: string): void => { shell.act(action, text); },
		select: (request: SelectRequest): void => { shell.select(request); },
		openSides: (open: BitSet<Direction>): void => { shell.openSides(open); },
		closeKey: (): void => { shell.closeKey(); },
		closeWindow: (): void => { shell.closeWindow(); },
		confirmDialog: (): void => { shell.confirmDialog(); },
		cancelDialog: (): void => { shell.cancelDialog(); },
		pasted: (clipboard: string): void => { shell.pasted(clipboard); },
		dropped: (paths: string[]): void => {
			const sent = [...paths];
			shell.dropped(move sent);
		},
		decorate: (d: Decoration): void => { shell.decorate(d); },
		undecorate: (id: int32): void => { shell.undecorate(id); },
		annotate: (a: Annotation): void => { shell.annotate(a); },
		unannotate: (id: int32): void => { shell.unannotate(id); },
		compress: (
			done: (nextMs: number | null) => void,
			failed: (error: string) => void,
		): void => { compressed(shell, done, failed); },
		frame: (
			done: (got: IoFrame) => void,
			failed: (error: string) => void,
		): void => { framed(shell, done, failed); },
		relight: (
			ink: CellInk | null,
			done: (rows: FrameRows) => void,
			failed: (error: string) => void,
		): void => {
			relit(shell, ink, done, failed);
		},
	};
}
