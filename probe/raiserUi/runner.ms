import { render } from "../../../neon/src/render/host";
import { flush } from "../../../neon/src/core/runtime";
import { Dispose } from "../../../neon/src/core/types";
import { bridgeHost, remoteOf, fire } from "./bridge";
import { Panel } from "./panel";

const host = bridgeHost();
let dispose: Dispose | null = null;

export function mount(slot: int32): void {
	const parent = remoteOf(slot);
	if (parent === null) { throw new Error("mount needs a slot"); }
	dispose = render(Panel("raiser"), host, parent);
}

export function unmount(): void {
	const d = dispose;
	if (d !== null) { d(); }
	dispose = null;
}

export function dispatch(handler: int32, x: number, y: number, timeStamp: number, button: number, pressed: boolean, pointerOrigin: boolean): void {
	fire(handler, x, y, timeStamp, button, pressed, pointerOrigin);
	flush();
}
