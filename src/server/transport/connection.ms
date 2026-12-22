import { recvAsync, sendAsync } from "std/net";
import { netSetNoSigpipe } from "std/net/sys";
import { append } from "../../pty/bytes";
import { MAX_PAYLOAD_BYTES } from "../protocol";
import { closeInUse } from "./sockets";

export const MAX_QUEUED_BYTES: int64 =
	(MAX_PAYLOAD_BYTES as int64) + 8 * 1024 * 1024;
const READ_CHUNK: int32 = 64 * 1024;
export const UNTAGGED: int32 = -1;

export enum CloseReason {
	Closed,
	PeerClosed,
	SendFailed,
	Backlogged,
}

struct Queued {
	bytes: uint8[];
	tag: int32;
}

struct TagBytes {
	tag: int32;
	bytes: int64;
}

function addBytes(ref counts: Vec<TagBytes>, tag: int32, bytes: int64): void {
	if (tag == UNTAGGED) { return; }
	for (let i = 0; i < counts.length; i++) {
		if (counts[i].tag == tag) {
			counts[i].bytes += bytes;
			return;
		}
	}
	counts.push({ tag: tag, bytes: bytes });
}

function ignoreData(chunk: uint8[]): void {}
function ignoreClose(reason: CloseReason): void {}
function ignoreIdle(): void {}
function ignoreSent(total: int64): void {}

export class Connection {
	readonly fd: int32;
	readonly readBytes: int32;
	private onData: (chunk: uint8[]) => void = ignoreData;
	private onClose: (reason: CloseReason) => void = ignoreClose;
	private onIdle: () => void = ignoreIdle;
	private onSent: (total: int64) => void = ignoreSent;
	private queue: Queued[] = [];
	private queuedBytes: int64 = 0;
	private tagged: Vec<TagBytes> = [];
	private flying: Vec<TagBytes> = [];
	private progressAt: float64 = 0;
	private sending: boolean = false;
	private reading: boolean = false;
	private open: boolean = true;
	private finishing: boolean = false;
	writes: int32 = 0;
	sentBytes: int64 = 0;

	// On macOS the I/O engine sends without MSG_NOSIGNAL: a write to a peer that
	// left raises SIGPIPE and ends the process unless the socket says otherwise,
	// as std's own HTTP server marks each client.
	constructor(fd: int32, readBytes: int32 = READ_CHUNK) {
		this.fd = fd;
		this.readBytes = readBytes;
		netSetNoSigpipe(fd);
	}

	isOpen(): boolean { return this.open; }

	start(
		onData: (chunk: uint8[]) => void,
		onClose: (reason: CloseReason) => void,
	): void {
		if (!this.open || this.reading) { return; }
		this.onData = onData;
		this.onClose = onClose;
		this.reading = true;
		const _reading = readLoop(this);
	}

	queued(): int64 { return this.queuedBytes; }

	queuedFor(tag: int32): int64 {
		for (const t of this.tagged) {
			if (t.tag == tag) { return t.bytes; }
		}
		return 0;
	}

	stalled(now: float64, quietMs: float64): boolean {
		return this.queuedBytes > 0 && now - this.progressAt > quietMs;
	}

	whenIdle(idle: () => void): void {
		if (!this.open) { return; }
		if (!this.sending) {
			idle();
			return;
		}
		this.onIdle = idle;
	}

	watchSent(sent: (total: int64) => void): void { this.onSent = sent; }

	send(bytes: uint8[], tag: int32 = UNTAGGED): boolean {
		if (!this.open || this.finishing) { return false; }
		if (bytes.length == 0) { return true; }
		if (this.queuedBytes == 0) { this.progressAt = performance.now(); }
		this.queuedBytes += bytes.length as int64;
		if (this.queuedBytes > MAX_QUEUED_BYTES) {
			this.end(CloseReason.Backlogged);
			return false;
		}
		this.queue.push({ bytes: bytes, tag: tag });
		addBytes(this.tagged, tag, bytes.length as int64);
		if (!this.sending) {
			this.sending = true;
			const _flushing = flushLoop(this);
		}
		return true;
	}

	close(): void { this.end(CloseReason.Closed); }

	finish(): void {
		if (!this.open) { return; }
		this.finishing = true;
		if (!this.sending) { this.end(CloseReason.Closed); }
	}

	end(reason: CloseReason): void {
		if (!this.open) { return; }
		this.open = false;
		this.queue = [];
		this.queuedBytes = 0;
		this.tagged = [];
		this.flying = [];
		closeInUse(this.fd);
		const onClose = this.onClose;
		this.onData = ignoreData;
		this.onClose = ignoreClose;
		this.onIdle = ignoreIdle;
		this.onSent = ignoreSent;
		onClose(reason);
	}

	deliver(chunk: uint8[]): void { this.onData(chunk); }

	drop(tag: int32): int64 {
		let dropped: int64 = 0;
		const kept: Queued[] = [];
		for (const q of this.queue) {
			if (q.tag == tag) {
				dropped += q.bytes.length as int64;
			} else {
				kept.push(q);
			}
		}
		this.queue = kept;
		this.queuedBytes -= dropped;
		addBytes(this.tagged, tag, -dropped);
		return dropped;
	}

	takeQueue(): uint8[] {
		const batch = this.queue;
		this.queue = [];
		if (batch.length == 0) {
			this.sending = false;
			if (this.finishing) { this.end(CloseReason.Closed); }
			const idle = this.onIdle;
			this.onIdle = ignoreIdle;
			idle();
			return [];
		}
		for (const q of batch) {
			addBytes(this.flying, q.tag, q.bytes.length as int64);
		}
		if (batch.length == 1) {
			return batch[0].bytes;
		}
		const joined: uint8[] = [];
		for (const q of batch) { joined.append(q.bytes); }
		return joined;
	}

	sent(count: int64): void {
		for (const f of this.flying) { addBytes(this.tagged, f.tag, -f.bytes); }
		this.flying = [];
		this.progressAt = performance.now();
		this.queuedBytes -= count;
		this.sentBytes += count;
		this.onSent(this.sentBytes);
	}
}

async function readLoop(c: Connection): Promise<void> {
	while (c.isOpen()) {
		const chunk = await recvAsync(c.fd, c.readBytes);
		if (!c.isOpen()) { return; }
		if (chunk.length == 0) {
			c.end(CloseReason.PeerClosed);
			return;
		}
		const bytes: uint8[] = [];
		bytes.append(chunk);
		c.deliver(bytes);
	}
}

async function flushLoop(c: Connection): Promise<void> {
	let batch = c.takeQueue();
	while (batch.length > 0) {
		c.writes += 1;
		const sent = await sendAsync(c.fd, batch);
		if (!c.isOpen()) { return; }
		if (sent < 0) {
			c.end(CloseReason.SendFailed);
			return;
		}
		c.sent(batch.length as int64);
		batch = c.takeQueue();
	}
}
