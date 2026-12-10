import { NativePty, open } from "./pty";
import { HeldPty, OutputSink, TAIL_BYTES, TailRing, childPid } from "./heldPty";

function held(command: string): HeldPty {
	const opened = NativePty.open(command, 80, 24);
	if (!opened.ok) { throw new Error(`open ${command}: ${opened.error.toString()}`); }
	return new HeldPty(opened.value, 1 as uint32, opened.value.childPid(), 80, 24);
}

function text(bytes: uint8[]): string { return bytes.asString(); }

interface Collected {
	sink: OutputSink;
	bytes: () => uint8[];
	setBehind: (behind: boolean) => void;
}

function collected(): Collected {
	let got: uint8[] = [];
	let lagging = false;
	return {
		sink: {
			behind: (): boolean => lagging,
			output: (bytes: uint8[]): void => { got = [...got, ...bytes]; },
		},
		bytes: (): uint8[] => got,
		setBehind: (behind: boolean): void => { lagging = behind; },
	};
}

async function pumpUntil(pane: HeldPty, sink: OutputSink | null, done: () => boolean, ms: int32 = 5000): Promise<boolean> {
	const deadline = Date.now() + ms;
	while (!done() && Date.now() < deadline) {
		if (!pane.pump(sink)) { await sleepAsync(2); }
	}
	return done();
}

test "a tail ring keeps the newest bytes once it is full" {
	const ring = new TailRing(4);
	ring.push("ab".asBytes());
	assert text(ring.contents()) == "ab" && ring.room() == 2;
	ring.push("cdef".asBytes());
	assert text(ring.contents()) == "cdef" && ring.room() == 0;
	ring.push("g".asBytes());
	assert text(ring.contents()) == "defg";
	ring.clear();
	assert ring.length() == 0 && ring.room() == 4;
}

when (!windows) {
	test "a held terminal's output reaches the attached server and the tail, and its exit is noted after the last byte" {
		const pane = held("printf held-output");
		defer pane.close();
		const c = collected();
		assert await pumpUntil(pane, c.sink, (): boolean => pane.drained()), "did not drain";
		assert text(c.bytes()).includes("held-output"), text(c.bytes());
		assert text(pane.tail()).includes("held-output");
		const exit = pane.exit();
		assert exit !== null && exit.code == 0;
		assert (pane.pid() as int32) > 0;
	}

	test "with no server attached the tail keeps only the newest TAIL_BYTES, ending with the last output" {
		const pane = held(`head -c ${TAIL_BYTES + 300000} /dev/zero | tr '\\0' a; printf END`);
		defer pane.close();
		assert await pumpUntil(pane, null, (): boolean => pane.drained(), 20000), "did not drain";
		const tail = pane.tail();
		assert tail.length == TAIL_BYTES, `${tail.length}`;
		assert text(tail.slice(tail.length - 3)) == "END";
	}

	test "a server that falls behind makes the program wait instead of losing output" {
		const pane = held("printf before; sleep 0.2; printf after");
		defer pane.close();
		const c = collected();
		c.setBehind(true);
		const _waited = await pumpUntil(pane, c.sink, (): boolean => false, 600);
		assert c.bytes().length == 0, text(c.bytes());
		c.setBehind(false);
		assert await pumpUntil(pane, c.sink, (): boolean => pane.drained()), "did not drain";
		assert text(c.bytes()).includes("beforeafter"), text(c.bytes());
	}

	test "after a planned cutoff the tail holds only what follows, keeps every byte, and the program waits once it is full" {
		const total = TAIL_BYTES + 200000;
		const pane = held(`printf old; sleep 0.3; head -c ${total} /dev/zero | tr '\\0' b; printf DONE`);
		defer pane.close();
		const c = collected();
		assert await pumpUntil(pane, c.sink, (): boolean => text(c.bytes()).includes("old")), "no early output";
		pane.cutoff();
		assert pane.tail().length == 0;
		const _filled = await pumpUntil(pane, null, (): boolean => false, 3000);
		assert !pane.drained(), "the program ran to the end while nobody kept its output";
		assert pane.tail().length == TAIL_BYTES, `${pane.tail().length}`;
		const kept = pane.tail();
		pane.adopted();
		const next = collected();
		assert await pumpUntil(pane, next.sink, (): boolean => pane.drained(), 20000), "did not drain after adoption";
		const all = [...kept, ...next.bytes()];
		assert all.length == total + 4, `${all.length} != ${total + 4}`;
		assert text(all.slice(all.length - 4)) == "DONE";
		assert !text(all).includes("old");
	}
}
