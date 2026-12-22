import { exists } from "std/fs";
import { close as closeFd, connectUnix, createUnixSocket } from "std/net";
import { CloseReason, Connection, MAX_QUEUED_BYTES } from "./connection";
import { ListenHandlers, listenUnix } from "./listen";
import {
	Sink,
	cleanUp,
	collect,
	dialed,
	echoing,
	freshPath,
	patternAt,
	patterned,
	until,
} from "./rig";

const MIB: int32 = 1024 * 1024;

class Accepted { c: Connection | null = null; }

test "a unix client's bytes echo back through the listener" {
	const path = freshPath();
	const listener = listenUnix(path, echoing());
	assert listener.ok;
	const client = await dialed(path);
	const sink = new Sink();
	collect(client, sink, true);
	assert client.send("hello".asBytes().slice(0));
	assert await until((): boolean => sink.text == "hello");
	client.close();
	assert sink.closed == CloseReason.Closed;
	listener.value.close();
	assert !exists(path);
	cleanUp(path);
}

test "two clients each get their own echo" {
	const path = freshPath();
	const listener = listenUnix(path, echoing());
	assert listener.ok;
	const first = await dialed(path);
	const second = await dialed(path);
	const one = new Sink();
	const two = new Sink();
	collect(first, one, true);
	collect(second, two, true);
	assert first.send("first".asBytes().slice(0));
	assert second.send("second".asBytes().slice(0));
	assert await until(
		(): boolean => one.text == "first" && two.text == "second",
	);
	first.close();
	second.close();
	listener.value.close();
	cleanUp(path);
}

test "8 MiB crosses both ways intact across uneven chunk boundaries" {
	const path = freshPath();
	const server = new Sink();
	const handlers: ListenHandlers = {
		accepted: (c: Connection): void => {
			c.start((chunk: uint8[]): void => {
				for (const b of chunk) {
					if (b != patternAt(server.count)) { server.patterned = false; }
					server.count += 1;
				}
				const _sent = c.send(chunk);
			}, (reason: CloseReason): void => { server.closed = reason; });
		},
		failed: (): void => {},
	};
	const listener = listenUnix(path, handlers);
	assert listener.ok;
	const client = await dialed(path);
	const sink = new Sink();
	collect(client, sink, false);
	const total: int64 = (8 * MIB) as int64;
	const sizes: int32[] = [1, 7, 4096, 65537, MIB + 3, 333];
	let sent: int64 = 0;
	let next: int32 = 0;
	while (sent < total) {
		const want = sizes[next % sizes.length] as int64;
		const size = (want < total - sent ? want : total - sent) as int32;
		assert client.send(patterned(sent, size));
		sent += size as int64;
		next += 1;
	}
	assert await until((): boolean => sink.count == total);
	assert server.count == total;
	assert server.patterned;
	assert sink.patterned;
	assert sink.closed === null;
	client.close();
	assert await until((): boolean => server.closed == CloseReason.PeerClosed);
	listener.value.close();
	cleanUp(path);
}

test "a reader that never reads is cut once its queue passes the limit" {
	const path = freshPath();
	const writer = new Accepted();
	const reason = new Sink();
	const handlers: ListenHandlers = {
		accepted: (c: Connection): void => {
			writer.c = c;
			c.start((chunk: uint8[]): void => {},
				(why: CloseReason): void => { reason.closed = why; });
		},
		failed: (): void => {},
	};
	const listener = listenUnix(path, handlers);
	assert listener.ok;
	const stalled = createUnixSocket();
	assert connectUnix(stalled, path) == 0;
	assert await until((): boolean => writer.c !== null);
	const w = writer.c!;
	const chunk = patterned(0, MIB);
	let pushed: int64 = 0;
	while (w.send(chunk)) {
		pushed += MIB as int64;
		await sleepAsync(1);
	}
	assert reason.closed == CloseReason.Backlogged;
	assert pushed >= MAX_QUEUED_BYTES - (MIB as int64);
	closeFd(stalled);
	listener.value.close();
	cleanUp(path);
}

test "messages queued while a write is in flight leave together in one write" {
	const path = freshPath();
	const writer = new Accepted();
	const handlers: ListenHandlers = {
		accepted: (c: Connection): void => {
			writer.c = c;
			c.start((chunk: uint8[]): void => {}, (why: CloseReason): void => {});
		},
		failed: (): void => {},
	};
	const listener = listenUnix(path, handlers);
	assert listener.ok;
	const client = await dialed(path);
	const sink = new Sink();
	collect(client, sink, false);
	assert await until((): boolean => writer.c !== null);
	const w = writer.c!;
	const parts: int32 = 10;
	for (let i: int32 = 0; i < parts; i++) {
		assert w.send(patterned((i * 100) as int64, 100));
	}
	assert await until((): boolean => sink.count == (parts * 100) as int64);
	assert sink.patterned;
	assert w.writes <= 2, `${w.writes} writes for ${parts} messages`;
	client.close();
	listener.value.close();
	cleanUp(path);
}

test "queued messages of one tag are dropped unsent and the rest still arrive in order" {
	const path = freshPath();
	const writer = new Accepted();
	const handlers: ListenHandlers = {
		accepted: (c: Connection): void => {
			writer.c = c;
			c.start((chunk: uint8[]): void => {}, (why: CloseReason): void => {});
		},
		failed: (): void => {},
	};
	const listener = listenUnix(path, handlers);
	assert listener.ok;
	const stalled = createUnixSocket();
	assert connectUnix(stalled, path) == 0;
	assert await until((): boolean => writer.c !== null);
	const w = writer.c!;
	const first = 4 * MIB;
	const dropped: uint8[] = [];
	for (let i: int32 = 0; i < 500; i++) { dropped.push(0xee); }
	assert w.send(patterned(0, first));
	assert w.send(dropped, 5);
	assert w.send(patterned(first as int64, 1000));
	assert w.send(dropped, 5);
	const before = w.queued();
	assert w.drop(5) == 1000;
	assert w.queued() == before - 1000;
	assert w.drop(5) == 0;
	const reader = new Connection(stalled);
	const sink = new Sink();
	collect(reader, sink, false);
	assert await until((): boolean => sink.count == (first + 1000) as int64);
	await sleepAsync(50);
	assert sink.count == (first + 1000) as int64;
	assert sink.patterned;
	reader.close();
	listener.value.close();
	cleanUp(path);
}

test "a finished connection delivers what it queued, then closes" {
	const path = freshPath();
	const writer = new Accepted();
	const handlers: ListenHandlers = {
		accepted: (c: Connection): void => {
			writer.c = c;
			c.start((chunk: uint8[]): void => {}, (why: CloseReason): void => {});
		},
		failed: (): void => {},
	};
	const listener = listenUnix(path, handlers);
	assert listener.ok;
	const client = await dialed(path);
	const sink = new Sink();
	collect(client, sink, false);
	assert await until((): boolean => writer.c !== null);
	const w = writer.c!;
	const total: int64 = (3 * MIB) as int64;
	assert w.send(patterned(0, MIB));
	assert w.send(patterned(MIB as int64, 2 * MIB));
	w.finish();
	assert !w.send(patterned(0, 1));
	assert await until((): boolean => sink.closed == CloseReason.PeerClosed);
	assert sink.count == total;
	assert sink.patterned;
	assert !w.isOpen();
	listener.value.close();
	cleanUp(path);
}
