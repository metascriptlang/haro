import { append } from "../pty/bytes";
import {
	HOLDER_HEADER_BYTES,
	HOLDER_MAX_PAYLOAD,
	HOLDER_VERSION,
	KIND_HELLO, KIND_SPAWN, KIND_INPUT, KIND_RESIZE, KIND_SIGNAL,
	KIND_RELEASE, KIND_GOODBYE, KIND_FOREGROUND, KIND_DRAIN,
	KIND_WELCOME, KIND_TAIL, KIND_OUTPUT, KIND_SPAWNED, KIND_SPAWN_FAILED,
	KIND_EXITED, KIND_BYE, KIND_FOREGROUND_IS,
	HelloPayload, SpawnPayload, ResizePayload, SignalPayload,
	GoodbyePayload, GoodbyeMode, PreviousMode,
	WelcomePayload, SpawnedPayload, SpawnFailedPayload, ExitedPayload,
	ForegroundIsPayload,
	HolderFrame, HolderDecodeError, HolderDecoder,
	encodeHello, encodeSpawn, encodeInput, encodeResize, encodeSignal,
	encodeRelease, encodeGoodbye, encodeForeground, encodeDrain,
	encodeWelcome, encodeTail, encodeOutput, encodeSpawned, encodeSpawnFailed,
	encodeExited, encodeBye, encodeForegroundIs,
	parseHelloPayload, parseSpawnPayload, parseResizePayload, parseSignalPayload,
	parseGoodbyePayload, parseWelcomePayload, parseSpawnedPayload,
	parseSpawnFailedPayload, parseExitedPayload, parseForegroundIsPayload,
	create, push, endOfStream,
} from "./holderProtocol";

function decodeAll(bytes: uint8[], chunkSize: int32): HolderFrame[] {
	const d = HolderDecoder.create();
	const out: HolderFrame[] = [];
	for (let at: int32 = 0; at < bytes.length; at += chunkSize) {
		const end = Math.min(at + chunkSize, bytes.length);
		const got = d.push(bytes[at..end].slice());
		if (!got.ok) { throw new Error(`decode error: ${got.error}`); }
		for (const f of got.value) { out.push(f); }
	}
	return out;
}

function sameBytes(a: uint8[], b: uint8[]): boolean {
	if (a.length != b.length) { return false; }
	for (let i: int32 = 0; i < a.length; i++) {
		if (a[i] != b[i]) { return false; }
	}
	return true;
}

function one(bytes: uint8[]): HolderFrame {
	const frames = decodeAll(bytes, bytes.length);
	if (frames.length != 1) { throw new Error(`expected 1 frame, got ${frames.length}`); }
	return frames[0];
}

function rawFrame(kind: uint8, pane: uint32, length: uint32): uint8[] {
	return [
		kind,
		(pane & 0xff) as uint8,
		((pane >> 8) & 0xff) as uint8,
		((pane >> 16) & 0xff) as uint8,
		((pane >> 24) & 0xff) as uint8,
		(length & 0xff) as uint8,
		((length >> 8) & 0xff) as uint8,
		((length >> 16) & 0xff) as uint8,
		((length >> 24) & 0xff) as uint8,
	];
}

test "Hello roundtrip: version survives encode/decode/parse" {
	const p: HelloPayload = { version: HOLDER_VERSION };
	const encoded = encodeHello(p);
	assert encoded.length > HOLDER_HEADER_BYTES;
	const f = one(encoded);
	assert f.kind == KIND_HELLO;
	assert f.pane == (0 as uint32);
	const got = parseHelloPayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) { assert got.value.version == HOLDER_VERSION; }
}

test "SpawnPayload roundtrip: all NativePty.open fields including nullable and env array" {
	const p: SpawnPayload = {
		commandLine: "/bin/bash",
		cols: 80,
		rows: 24,
		cwd: "/home/user",
		cellWidth: 7,
		cellHeight: 14,
		shellScripts: "/etc/shell.d",
		env: ["HOME=/home/user", "TERM=xterm-256color"],
	};
	const f = one(encodeSpawn(5 as uint32, p));
	assert f.kind == KIND_SPAWN;
	assert f.pane == (5 as uint32);
	const got = parseSpawnPayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) {
		const v = got.value;
		assert v.commandLine == "/bin/bash";
		assert v.cols == 80 && v.rows == 24;
		assert v.cwd == "/home/user";
		assert v.cellWidth == 7 && v.cellHeight == 14;
		assert v.shellScripts == "/etc/shell.d";
		assert v.env.length == 2;
		assert v.env[0] == "HOME=/home/user";
		assert v.env[1] == "TERM=xterm-256color";
	}
}

test "SpawnPayload roundtrip: null optional fields and empty env" {
	const p: SpawnPayload = {
		commandLine: "sh",
		cols: 80, rows: 24,
		cwd: null,
		cellWidth: 0, cellHeight: 0,
		shellScripts: null,
		env: [],
	};
	const f = one(encodeSpawn(1 as uint32, p));
	const got = parseSpawnPayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) {
		assert got.value.cwd === null;
		assert got.value.shellScripts === null;
		assert got.value.env.length == 0;
	}
}

test "ResizePayload roundtrip: cols, rows and optional cell geometry" {
	const p: ResizePayload = { cols: 132, rows: 50, cellWidth: 7, cellHeight: 14 };
	const f = one(encodeResize(2 as uint32, p));
	assert f.kind == KIND_RESIZE && f.pane == (2 as uint32);
	const got = parseResizePayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) {
		assert got.value.cols == 132 && got.value.rows == 50;
		assert got.value.cellWidth == 7 && got.value.cellHeight == 14;
	}
	const p0: ResizePayload = { cols: 80, rows: 24, cellWidth: 0, cellHeight: 0 };
	const got0 = parseResizePayload(one(encodeResize(1 as uint32, p0)).payload);
	assert got0.ok;
	if (got0.ok) { assert got0.value.cellWidth == 0 && got0.value.cellHeight == 0; }
}

test "SignalPayload roundtrip" {
	const p: SignalPayload = { signal: 15 };
	const f = one(encodeSignal(3 as uint32, p));
	assert f.kind == KIND_SIGNAL && f.pane == (3 as uint32);
	const got = parseSignalPayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) { assert got.value.signal == 15; }
}

test "GoodbyePayload roundtrip preserves both modes" {
	for (const mode of [GoodbyeMode.Handover, GoodbyeMode.Shutdown]) {
		const p: GoodbyePayload = { mode: mode };
		const f = one(encodeGoodbye(p));
		assert f.kind == KIND_GOODBYE;
		assert f.pane == (0 as uint32);
		const got = parseGoodbyePayload(f.payload);
		assert got.ok, got.ok ? "" : got.error;
		if (got.ok) { assert got.value.mode == mode; }
	}
}

test "WelcomePayload roundtrip with panes: running and exited" {
	const exitedCode: int32 | null = 0;
	const noSignal: int32 | null = null;
	const noCode: int32 | null = null;
	const killedBySigterm: int32 | null = 15;
	const p: WelcomePayload = {
		version: HOLDER_VERSION,
		instance: "inst-abc",
		pid: 42 as uint32,
		build: "build-xyz",
		draining: true,
		previous: PreviousMode.Handover, login: 100127,
		panes: [
			{ id: 1 as uint32, pid: 100 as uint32, cols: 80, rows: 24, exit: null },
			{
				id: 2 as uint32, pid: 101 as uint32, cols: 160, rows: 48,
				exit: { code: exitedCode, signal: noSignal },
			},
			{
				id: 3 as uint32, pid: 102 as uint32, cols: 80, rows: 24,
				exit: { code: noCode, signal: killedBySigterm },
			},
		],
	};
	const f = one(encodeWelcome(p));
	assert f.kind == KIND_WELCOME && f.pane == (0 as uint32);
	const got = parseWelcomePayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) {
		const v = got.value;
		assert v.version == HOLDER_VERSION;
		assert v.instance == "inst-abc";
		assert v.pid == (42 as uint32);
		assert v.draining == true;
		assert v.previous == PreviousMode.Handover;
		assert v.panes.length == 3;
		assert v.panes[0].exit === null;
		const p2 = v.panes[1];
		assert p2.exit !== null;
		if (p2.exit !== null) {
			assert p2.exit.code === 0;
			assert p2.exit.signal === null;
		}
		const p3 = v.panes[2];
		assert p3.exit !== null;
		if (p3.exit !== null) {
			assert p3.exit.code === null;
			assert p3.exit.signal === 15;
		}
	}
}

test "WelcomePayload roundtrip: empty pane list and PreviousMode.None" {
	const p: WelcomePayload = {
		version: HOLDER_VERSION,
		instance: "i",
		pid: 1 as uint32,
		build: "b",
		draining: false,
		previous: PreviousMode.None, login: 100127,
		panes: [],
	};
	const f = one(encodeWelcome(p));
	const got = parseWelcomePayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) {
		assert got.value.previous == PreviousMode.None;
		assert got.value.panes.length == 0;
	}
}

test "a holder from before logins were told is read, and names none" {
	const got = parseWelcomePayload([
		...`{"version":1,"instance":"i","pid":7,"build":"b","draining":false,"previous":"Crash","panes":[]}`
			.asBytes(),
	]);
	assert got.ok && got.value.login === null, got.ok ? "" : got.error;
}

test "WelcomePayload: PreviousMode.Crash roundtrips" {
	const p: WelcomePayload = {
		version: HOLDER_VERSION, instance: "i", pid: 1 as uint32, build: "b",
		draining: false, previous: PreviousMode.Crash, login: 100127, panes: [],
	};
	const encoded = encodeWelcome(p);
	const got = parseWelcomePayload(encoded[HOLDER_HEADER_BYTES..encoded.length].slice());
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) { assert got.value.previous == PreviousMode.Crash; }
}

test "SpawnedPayload roundtrip" {
	const p: SpawnedPayload = { pid: 99999 as uint32 };
	const f = one(encodeSpawned(7 as uint32, p));
	assert f.kind == KIND_SPAWNED && f.pane == (7 as uint32);
	const got = parseSpawnedPayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) { assert got.value.pid == (99999 as uint32); }
}

test "SpawnFailedPayload roundtrip" {
	const p: SpawnFailedPayload = { error: "cannot open PTY: permission denied" };
	const f = one(encodeSpawnFailed(4 as uint32, p));
	assert f.kind == KIND_SPAWN_FAILED && f.pane == (4 as uint32);
	const got = parseSpawnFailedPayload(f.payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) { assert got.value.error == "cannot open PTY: permission denied"; }
}

test "ExitedPayload roundtrip: code, signal and both-null" {
	const withCode: ExitedPayload = { exit: { code: 0 as int32 | null, signal: null } };
	const f1 = one(encodeExited(3 as uint32, withCode));
	assert f1.kind == KIND_EXITED;
	const got1 = parseExitedPayload(f1.payload);
	assert got1.ok, got1.ok ? "" : got1.error;
	if (got1.ok) {
		assert got1.value.exit.code === 0;
		assert got1.value.exit.signal === null;
	}

	const withSignal: ExitedPayload = { exit: { code: null, signal: 9 as int32 | null } };
	const f2 = one(encodeExited(3 as uint32, withSignal));
	const got2 = parseExitedPayload(f2.payload);
	assert got2.ok, got2.ok ? "" : got2.error;
	if (got2.ok) {
		assert got2.value.exit.code === null;
		assert got2.value.exit.signal === 9;
	}
}

test "ForegroundIsPayload roundtrip: active pgid with busy/foreground/unseen; idle -1" {
	const active: ForegroundIsPayload = { pgid: 1234, busy: true, foreground: "vim", unseen: false };
	const f1 = one(encodeForegroundIs(2 as uint32, active));
	assert f1.kind == KIND_FOREGROUND_IS && f1.pane == (2 as uint32);
	const got1 = parseForegroundIsPayload(f1.payload);
	assert got1.ok, got1.ok ? "" : got1.error;
	if (got1.ok) {
		assert got1.value.pgid == 1234;
		assert got1.value.busy == true;
		assert got1.value.foreground == "vim";
		assert got1.value.unseen == false;
	}

	const none: ForegroundIsPayload = { pgid: -1, busy: false, foreground: "", unseen: true };
	const f2 = one(encodeForegroundIs(2 as uint32, none));
	const got2 = parseForegroundIsPayload(f2.payload);
	assert got2.ok, got2.ok ? "" : got2.error;
	if (got2.ok) {
		assert got2.value.pgid == -1;
		assert got2.value.busy == false;
		assert got2.value.unseen == true;
	}
}

test "INPUT binary frame preserves exact bytes and large pane id" {
	const bytes: uint8[] = [0, 1, 127, 128, 255];
	const f = one(encodeInput(0xdeadbeef as uint32, bytes));
	assert f.kind == KIND_INPUT;
	assert f.pane == (0xdeadbeef as uint32);
	assert sameBytes(f.payload, bytes);
}

test "OUTPUT binary frame preserves exact bytes" {
	const bytes: uint8[] = [65, 66, 67, 10];
	const f = one(encodeOutput(1 as uint32, bytes));
	assert f.kind == KIND_OUTPUT && f.pane == (1 as uint32);
	assert sameBytes(f.payload, bytes);
}

test "TAIL binary frame with empty bytes" {
	const f = one(encodeTail(2 as uint32, []));
	assert f.kind == KIND_TAIL && f.pane == (2 as uint32);
	assert f.payload.length == 0;
}

test "empty-payload frames: RELEASE, DRAIN, FOREGROUND, BYE" {
	const release = one(encodeRelease(5 as uint32));
	assert release.kind == KIND_RELEASE && release.pane == (5 as uint32);
	assert release.payload.length == 0;

	const drain = one(encodeDrain());
	assert drain.kind == KIND_DRAIN && drain.pane == (0 as uint32);
	assert drain.payload.length == 0;

	const fg = one(encodeForeground(3 as uint32));
	assert fg.kind == KIND_FOREGROUND && fg.pane == (3 as uint32);
	assert fg.payload.length == 0;

	const bye = one(encodeBye());
	assert bye.kind == KIND_BYE && bye.pane == (0 as uint32);
	assert bye.payload.length == 0;
}

test "multiple frames in one chunk are decoded in order" {
	const f1 = encodeHello({ version: HOLDER_VERSION });
	const bytes: uint8[] = [65, 66, 67];
	const f2 = encodeInput(2 as uint32, bytes);
	const f3 = encodeDrain();
	const combined: uint8[] = [];
	combined.append(f1);
	combined.append(f2);
	combined.append(f3);
	const frames = decodeAll(combined, combined.length);
	assert frames.length == 3;
	assert frames[0].kind == KIND_HELLO;
	assert frames[1].kind == KIND_INPUT && frames[1].pane == (2 as uint32);
	assert sameBytes(frames[1].payload, bytes);
	assert frames[2].kind == KIND_DRAIN && frames[2].payload.length == 0;
}

test "split at every byte boundary yields the same frames" {
	const welcomePayload: WelcomePayload = {
		version: HOLDER_VERSION,
		instance: "abc123",
		pid: 12345 as uint32,
		build: "v1.0.0",
		draining: false,
		previous: PreviousMode.None, login: 100127,
		panes: [
			{ id: 1 as uint32, pid: 54321 as uint32, cols: 80, rows: 24, exit: null },
		],
	};
	const tailBytes: uint8[] = [72, 101, 108, 108, 111];
	const combined: uint8[] = [];
	combined.append(encodeWelcome(welcomePayload));
	combined.append(encodeTail(1 as uint32, tailBytes));

	const baseline = decodeAll(combined, combined.length);
	assert baseline.length == 2;

	const byOne = decodeAll(combined, 1);
	assert byOne.length == 2;
	assert byOne[0].kind == KIND_WELCOME && byOne[1].kind == KIND_TAIL;
	assert sameBytes(byOne[1].payload, tailBytes);

	const got = parseWelcomePayload(byOne[0].payload);
	assert got.ok, got.ok ? "" : got.error;
	if (got.ok) {
		assert got.value.panes.length == 1;
		assert got.value.panes[0].id == (1 as uint32);
	}
}

test "pane id round-trips through u32LE encoding at boundary values" {
	for (const id of [
		0 as uint32,
		1 as uint32,
		127 as uint32,
		128 as uint32,
		255 as uint32,
		256 as uint32,
		65535 as uint32,
		65536 as uint32,
		0x7fffffff as uint32,
		0x80000000 as uint32,
		0xffffffff as uint32,
	]) {
		const f = one(encodeRelease(id));
		assert f.pane == id, `pane id ${id} did not round-trip`;
	}
}

test "oversized frame is rejected before payload allocation" {
	const bigLen = (HOLDER_MAX_PAYLOAD + 1) as uint32;
	const header = rawFrame(KIND_HELLO, 0 as uint32, bigLen);
	const d = HolderDecoder.create();
	const got = d.push(header);
	assert !got.ok && got.error == HolderDecodeError.OversizedFrame, `expected OversizedFrame`;
	const again = d.push([]);
	assert !again.ok && again.error == HolderDecodeError.OversizedFrame;
}

test "a frame of a kind this build does not know decodes, so a newer peer's frame reaches the dispatcher that skips it" {
	for (const kind of [0 as uint8, 10 as uint8, 100 as uint8, 109 as uint8, 255 as uint8]) {
		const bytes = rawFrame(kind, 3 as uint32, 2 as uint32);
		bytes.append([7, 8] as uint8[]);
		bytes.append(encodeHello({ version: HOLDER_VERSION }));
		const d = HolderDecoder.create();
		const got = d.push(bytes);
		assert got.ok && got.value.length == 2, `kind ${kind}`;
		if (got.ok) {
			assert got.value[0].kind == kind && got.value[0].pane == 3 && got.value[0].payload.length == 2;
			assert got.value[1].kind == KIND_HELLO;
		}
	}
}

test "fewer than 9 bytes at end of stream: TruncatedHeader" {
	const fullHeader = rawFrame(KIND_HELLO, 0 as uint32, 0 as uint32);
	for (let cut: int32 = 1; cut < HOLDER_HEADER_BYTES; cut++) {
		const d = HolderDecoder.create();
		const got = d.push(fullHeader[0..cut].slice());
		assert got.ok && got.value.length == 0, `cut=${cut}`;
		assert d.pending.length == cut, `cut=${cut}`;
		assert endOfStream(d) == HolderDecodeError.TruncatedHeader, `cut=${cut}`;
	}
}

test "header complete but payload absent at end of stream: TruncatedPayload" {
	const d = HolderDecoder.create();
	const header = rawFrame(KIND_HELLO, 0 as uint32, 10 as uint32);
	const partial: uint8[] = [65, 66, 67, 68, 69];
	const r1 = d.push(header);
	assert r1.ok && r1.value.length == 0;
	const r2 = d.push(partial);
	assert r2.ok && r2.value.length == 0;
	assert d.pending.length == HOLDER_HEADER_BYTES + 5;
	assert endOfStream(d) == HolderDecodeError.TruncatedPayload;
}

test "clean EOF when no bytes pending" {
	const d = HolderDecoder.create();
	assert endOfStream(d) === null;
	const r = d.push(encodeHello({ version: HOLDER_VERSION }));
	assert r.ok && r.value.length == 1;
	assert d.pending.length == 0;
	assert endOfStream(d) === null;
}

test "malformed JSON in control payload is rejected by parse" {
	const notJson: uint8[] = [110, 111, 116, 32, 106, 115, 111, 110];
	const got = parseHelloPayload(notJson);
	assert !got.ok;

	const truncatedJson: uint8[] = [123, 34, 118];
	const got2 = parseWelcomePayload(truncatedJson);
	assert !got2.ok;
}

test "a peer of another version and with fields this build does not know is understood" {
	const hello = parseHelloPayload([...`{"version":${HOLDER_VERSION + 1},"resume":true}`.asBytes()]);
	assert hello.ok, hello.ok ? "" : hello.error;
	const text = `{"version":0,"instance":"i","pid":7,"build":"b","draining":false,"previous":"Handover","seat":"x",` +
		`"panes":[{"id":1,"pid":2,"cols":80,"rows":24,"exit":null,"title":"t"}]}`;
	const welcome = parseWelcomePayload([...text.asBytes()]);
	assert welcome.ok, welcome.ok ? "" : welcome.error;
	if (welcome.ok) { assert welcome.value.version == 0 && welcome.value.panes[0].cols == 80; }
}

test "every control payload as version 1 writes it still parses, so a field added later must be nullable" {
	const v1: string[] = [
		`{"version":1}`,
		`{"commandLine":"sh","cols":80,"rows":24,"cwd":null,"cellWidth":8,"cellHeight":16,"shellScripts":null,"env":[]}`,
		`{"cols":80,"rows":24,"cellWidth":8,"cellHeight":16}`,
		`{"signal":15}`,
		`{"mode":"Handover"}`,
		`{"version":1,"instance":"i","pid":7,"build":"b","draining":false,"previous":"Crash",` +
			`"panes":[{"id":1,"pid":2,"cols":80,"rows":24,"exit":{"code":0,"signal":null}}]}`,
		`{"pid":9}`,
		`{"error":"no"}`,
		`{"exit":{"code":null,"signal":9}}`,
		`{"pgid":4,"busy":true,"foreground":"claude","unseen":false}`,
	];
	const errors: string[] = [];
	const hello = parseHelloPayload([...v1[0].asBytes()]);
	if (!hello.ok) { errors.push(`hello: ${hello.error}`); }
	const spawn = parseSpawnPayload([...v1[1].asBytes()]);
	if (!spawn.ok) { errors.push(`spawn: ${spawn.error}`); }
	const resize = parseResizePayload([...v1[2].asBytes()]);
	if (!resize.ok) { errors.push(`resize: ${resize.error}`); }
	const signal = parseSignalPayload([...v1[3].asBytes()]);
	if (!signal.ok) { errors.push(`signal: ${signal.error}`); }
	const goodbye = parseGoodbyePayload([...v1[4].asBytes()]);
	if (!goodbye.ok) { errors.push(`goodbye: ${goodbye.error}`); }
	const welcome = parseWelcomePayload([...v1[5].asBytes()]);
	if (!welcome.ok) { errors.push(`welcome: ${welcome.error}`); }
	const spawned = parseSpawnedPayload([...v1[6].asBytes()]);
	if (!spawned.ok) { errors.push(`spawned: ${spawned.error}`); }
	const failed = parseSpawnFailedPayload([...v1[7].asBytes()]);
	if (!failed.ok) { errors.push(`spawn failed: ${failed.error}`); }
	const exited = parseExitedPayload([...v1[8].asBytes()]);
	if (!exited.ok) { errors.push(`exited: ${exited.error}`); }
	const foreground = parseForegroundIsPayload([...v1[9].asBytes()]);
	if (!foreground.ok) { errors.push(`foreground is: ${foreground.error}`); }
	assert errors.length == 0, errors.join("; ");
}

test "failed decoder returns its error on subsequent pushes" {
	const header = rawFrame(KIND_OUTPUT, 0 as uint32, (HOLDER_MAX_PAYLOAD + 1) as uint32);
	const d = HolderDecoder.create();
	const first = d.push(header);
	assert !first.ok && first.error == HolderDecodeError.OversizedFrame;
	const second = d.push(encodeHello({ version: HOLDER_VERSION }));
	assert !second.ok && second.error == HolderDecodeError.OversizedFrame;
	assert endOfStream(d) == HolderDecodeError.OversizedFrame;
}

test "coalesced frames from independent pushes produce same result as single push" {
	const frames = [
		encodeHello({ version: HOLDER_VERSION }),
		encodeSpawn(1 as uint32, {
			commandLine: "sh", cols: 80, rows: 24, cwd: null,
			cellWidth: 0, cellHeight: 0, shellScripts: null, env: [],
		}),
		encodeOutput(1 as uint32, [65, 66]),
		encodeForegroundIs(1 as uint32, { pgid: 1000, busy: false, foreground: "", unseen: false }),
		encodeBye(),
	];
	const combined: uint8[] = [];
	for (const f of frames) { combined.append(f); }

	const allAtOnce = decodeAll(combined, combined.length);
	const oneByOne = decodeAll(combined, 1);
	assert allAtOnce.length == frames.length;
	assert oneByOne.length == frames.length;
	for (let i: int32 = 0; i < frames.length; i++) {
		assert allAtOnce[i].kind == oneByOne[i].kind, `frame ${i} kind mismatch`;
		assert allAtOnce[i].pane == oneByOne[i].pane, `frame ${i} pane mismatch`;
		assert sameBytes(allAtOnce[i].payload, oneByOne[i].payload), `frame ${i} payload mismatch`;
	}
}

function frameText(bytes: uint8[]): string {
	const header = bytes.slice(0, HOLDER_HEADER_BYTES).join(" ");
	return `${header}|${bytes.slice(HOLDER_HEADER_BYTES).asString()}`;
}

test "a frame is its kind, then its pane and length as little-endian u32, then its bytes" {
	assert frameText(encodeInput(0x04030201 as uint32, [104, 105])) == "3 1 2 3 4 2 0 0 0|hi";
	assert frameText(encodeOutput(1 as uint32, [104, 105])) == "103 1 0 0 0 2 0 0 0|hi";
	assert frameText(encodeTail(1 as uint32, [104, 105])) == "102 1 0 0 0 2 0 0 0|hi";
	assert frameText(encodeRelease(7 as uint32)) == "6 7 0 0 0 0 0 0 0|";
	assert frameText(encodeForeground(7 as uint32)) == "8 7 0 0 0 0 0 0 0|";
	assert frameText(encodeDrain()) == "9 0 0 0 0 0 0 0 0|";
	assert frameText(encodeBye()) == "107 0 0 0 0 0 0 0 0|";
	const long = encodeInput(1 as uint32, "x".repeat(0x010203).asBytes());
	assert long.slice(0, HOLDER_HEADER_BYTES).join(" ") == "3 1 0 0 0 3 2 1 0";
}

test "a server's control frames keep the exact text version 1 writes" {
	assert frameText(encodeHello({ version: 1 })) == `1 0 0 0 0 13 0 0 0|{"version":1}`;
	assert frameText(encodeSpawn(5 as uint32, {
		commandLine: "sh", cols: 80, rows: 24, cwd: null, cellWidth: 8,
		cellHeight: 16, shellScripts: "/s", env: ["A=1"],
	})) == "2 5 0 0 0 115 0 0 0|" +
		`{"commandLine":"sh","cols":80,"rows":24,"cwd":null,"cellWidth":8,` +
		`"cellHeight":16,"shellScripts":"/s","env":["A=1"]}`;
	assert frameText(encodeResize(5 as uint32, {
		cols: 80, rows: 24, cellWidth: 8, cellHeight: 16,
	})) == `4 5 0 0 0 51 0 0 0|{"cols":80,"rows":24,"cellWidth":8,"cellHeight":16}`;
	assert frameText(encodeSignal(5 as uint32, { signal: 15 })) ==
		`5 5 0 0 0 13 0 0 0|{"signal":15}`;
	assert frameText(encodeGoodbye({ mode: GoodbyeMode.Handover })) ==
		`7 0 0 0 0 19 0 0 0|{"mode":"Handover"}`;
	assert frameText(encodeGoodbye({ mode: GoodbyeMode.Shutdown })) ==
		`7 0 0 0 0 19 0 0 0|{"mode":"Shutdown"}`;
}

test "a holder's control frames keep the exact text version 1 writes" {
	const welcome = encodeWelcome({
		version: 1, instance: "i", pid: 7 as uint32, build: "b",
		draining: false, previous: PreviousMode.Crash, login: 100127,
		panes: [
			{ id: 1 as uint32, pid: 2 as uint32, cols: 80, rows: 24, exit: null },
			{
				id: 2 as uint32, pid: 3 as uint32, cols: 80, rows: 24,
				exit: { code: 0 as int32 | null, signal: null },
			},
		],
	});
	assert welcome.slice(HOLDER_HEADER_BYTES).asString() ==
		`{"version":1,"instance":"i","pid":7,"build":"b","draining":false,` +
		`"previous":"Crash","panes":[` +
		`{"id":1,"pid":2,"cols":80,"rows":24,"exit":null},` +
		`{"id":2,"pid":3,"cols":80,"rows":24,"exit":{"code":0,"signal":null}}],` +
		`"login":100127}`;
	assert welcome[0] == KIND_WELCOME;
	assert frameText(encodeSpawned(1 as uint32, { pid: 9 as uint32 })) ==
		`104 1 0 0 0 9 0 0 0|{"pid":9}`;
	assert frameText(encodeSpawnFailed(1 as uint32, { error: "no" })) ==
		`105 1 0 0 0 14 0 0 0|{"error":"no"}`;
	assert frameText(encodeExited(1 as uint32, {
		exit: { code: null, signal: 9 as int32 | null },
	})) == `106 1 0 0 0 33 0 0 0|{"exit":{"code":null,"signal":9}}`;
	assert frameText(encodeForegroundIs(1 as uint32, {
		pgid: 4, busy: true, foreground: "vi", unseen: false,
	})) == `108 1 0 0 0 55 0 0 0|` +
		`{"pgid":4,"busy":true,"foreground":"vi","unseen":false}`;
}
