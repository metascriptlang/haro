import { removeAll } from "std/fs";
import { join } from "std/fs/path";
import { tmpDir } from "std/os";
import { CloseReason, Connection } from "./connection";
import { connectToUnix } from "./dial";
import { ListenHandlers } from "./listen";

export class Sink {
	count: int64 = 0;
	text: string = "";
	patterned: boolean = true;
	closed: CloseReason | null = null;
}

export function patternAt(i: int64): uint8 { return ((i * 31) % 251) as uint8; }

export function patterned(from: int64, length: int32): uint8[] {
	let bytes: uint8[] = [];
	for (let i: int32 = 0; i < length; i++) {
		bytes.push(patternAt(from + (i as int64)));
	}
	return bytes;
}

export function collect(c: Connection, sink: Sink, keepText: boolean): void {
	c.start((chunk: uint8[]): void => {
		for (const b of chunk) {
			if (b != patternAt(sink.count)) { sink.patterned = false; }
			sink.count += 1;
		}
		if (keepText) { sink.text += chunk.asString(); }
	}, (reason: CloseReason): void => { sink.closed = reason; });
}

export function echoing(): ListenHandlers {
	return {
		accepted: (c: Connection): void => {
			c.start((chunk: uint8[]): void => { const _sent = c.send(chunk); },
				(reason: CloseReason): void => {});
		},
		failed: (): void => {},
	};
}

export async function until(done: () => boolean): Promise<boolean> {
	const deadline = Date.now() + 10000;
	while (!done()) {
		if (Date.now() > deadline) { return false; }
		await sleepAsync(1);
	}
	return true;
}

export let dirs: int32 = 0;

export function freshPath(): string {
	dirs += 1;
	const dir = join(tmpDir(), `haro-transport-${Date.now()}-${dirs}`);
	return join(dir, "s.sock");
}

export function cleanUp(path: string): void {
	const _removed = removeAll(path.slice(0, path.lastIndexOf("/")));
}

export async function dialed(path: string): Promise<Connection> {
	const got = await connectToUnix(path, 2000);
	if (!got.ok) { throw new Error(`no connection to ${path}`); }
	return got.value;
}
