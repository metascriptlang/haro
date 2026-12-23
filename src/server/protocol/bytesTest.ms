import { ProgramNeed, ProgramState } from "../../vt/programStatus";
import { Axis } from "../../workspace/tree";
import {
	CommandKind,
	Direction,
	WorkspaceCommand,
} from "../../workspace/workspace";
import { Decoder, create, push } from "./decoder";
import { encode } from "./encode";
import { Message, MessageKind } from "./message";
import { commands, events, messages, pane, withContext } from "./rig";
import { OLDEST_PROTOCOL, PROTOCOL_VERSION, greet } from "./version";

const MESSAGE_FRAMES: string[] = [
	"0000002000000000110100000051000000190000000f767420312e322e332b61626320" +
		"c3a9",
	"00000029010000001100001092000000000000000c3466363466306131623263330000" +
		"0005302e322e300001871f",
	"0000000002",
	"0000010803000000020000000100000005466972737401000000010000005100000019" +
		"00000002000000054275696c6401000000040000005000000018000000020000000100" +
		"000001010000000b6c6f677320c3a9f09f9a8001003fd4000000000000000000000100" +
		"ffdfffffffffffff0000000000000000000000190000001801013ff000000000000000" +
		"00000002010000000100000000000000070000001a00000000000000370000000c00ff" +
		"fffffd01000000027fffffffffffffff0000001a0000000d000000370000000b000000" +
		"0201000000020000000400000002000000000009000000000000000000000000000000" +
		"000000000000000000000000000900010000000400000000",
	"000000160400000001000000190000001800000000051b5b4800ff",
	"00000015050500000002010000000b6c6f677320c3a9f09f9a80",
	"0000001e06020000000300000001010000000100000029000000000000002800000018",
	"0000000c0700000002000000040300ff0a",
	"000000150800000002ffffffffffffffff000000051b5d303b07",
	"0000000809000000840000002b",
	"000000080a00000002fffffff7",
	"000000130b000000020000000b70747920c3a920676f6e65",
	"000000040c00000003",
	"000000050d0000000301",
	"0000000d0e000000096e6f706520f09f9a80",
	"000000000f",
	"0000000010",
	"0000000011",
	"0000007a120000000200000022756e6978202f72756e2f757365722f313030302f6861" +
		"726f2f6861726f2e736f636b000000187461696c6e6574203130302e3130302e312e31" +
		"3a3736383100000003000000056c6f63616c0000001d706572736f6e406578616d706c" +
		"652e636f6d206f6e206275696c642d3100000002c3a9",
	"0000000c13ffffffffffffffffffffffff",
	"00000008140000000000000007",
	"0000000015",
	"00000005160000000301",
	"0000000c1700000003ffffffffffffffff",
	"0000002a180000000400000006636c617564650000000561312d62320000000f2d2d6d" +
		"6f64656c206f70757320c3a9",
	"000000041900000004",
	"000000001a",
	"000000001b",
	"000000001c",
	"0000002d1d000000040000000400000006636c61756465000000082d2d726573756d" +
		"650000000561312d623200000002c3a9",
	"000000041e00000004",
	"000000101f0000000400000001000000042d7a7368",
];

const COMMAND_FRAMES: string[] = [
	"000000010500",
	"00000005050100000003",
	"000000050502ffffffff",
	"00000005050380000000",
	"0000000505047fffffff",
	"00000015050500000002010000000b6c6f677320c3a9f09f9a80",
	"0000000605050000000200",
	"000000070506000000050100",
	"000000070506000000050001",
	"00000005050700000006",
	"00000005050800000007",
	"0000000305090300",
	"000000070509000100000009",
	"00000005050affffffff",
	"00000006050b0000000003",
	"0000000a050c0000000800fffffffc",
	"00000001050d",
	"0000000905130000000100000002",
	"00000001050e",
	"00000002050f00",
	"00000011050f010000000b6c6f677320c3a9f09f9a80",
	"00000005051000000002",
	"0000000e051100000002000000054275696c64",
	"00000005051200000004",
];

const EVENT_FRAMES: string[] = [
	"00000005060000000001",
	"0000002306010000000200000001010000000b6c6f677320c3a9f09f9a800000000200" +
		"0100000002",
	"0000000606010000000000",
	"0000001e06020000000300000001010000000100000029000000000000002800000018",
	"0000001a060200000004000000020000000000000000000000005100000019",
	"0000001506030000000300000001000000020000000300000004",
	"0000000a0604000000010100000003",
	"0000000606040000000100",
	"00000005060500000003",
	"000000010606",
];

const LAYOUT_PAYLOAD =
	"0000000200000001000000054669727374010000000100000051000000190000000200" +
		"0000054275696c64010000000400000050000000180000000200000001000000010100" +
		"00000b6c6f677320c3a9f09f9a8001003fd4000000000000000000000100ffdfffffff" +
		"ffffff0000000000000000000000190000001801013ff0000000000000000000000201" +
		"0000000100000000000000070000001a00000000000000370000000c00fffffffd0100" +
		"0000027fffffffffffffff0000001a0000000d000000370000000b0000000201000000" +
		"0200000004000000020000000000090000000000000000000000000000000000000000" +
		"0000000000000000090001000000040000000100000002000000052f776f726b000000" +
		"052f776f726b00000004776f726b000000017200000001620000000000000001000000" +
		"056275696c64000000030000000200000028000000046d616b65000000054275696c64" +
		"0000000d5768696368207461726765743f";
const SEEN_TURNS_FIELDS =
	"00000000000000050000000000000003000000020000000376696d00000005612e7478" +
		"74";
const AGENT_FIELD =
	"00000006636c61756465";
const UPSTREAM_FIELDS =
	"000000086f726967696e2f62000000020000000501";

struct Greeting {
	version: uint32;
	frame: string;
}

const WELCOME_FRAMES: Greeting[] = [
	{
		version: 10,
		frame:
			"0000000e010000000a00000007000000027674",
	},
	{
		version: 11,
		frame:
			"00000016010000000b000000070000000276740000000434663634",
	},
	{
		version: 12,
		frame:
			"0000001e010000000c000000070000000276740000000434663634000000000000" +
				"0000",
	},
	{
		version: 14,
		frame:
			"0000001e010000000e000000070000000276740000000434663634000000000000" +
				"0000",
	},
	{
		version: 15,
		frame:
			"0000001f010000000f00000007000000027674000000043466363400000005302e" +
				"322e30",
	},
	{
		version: 17,
		frame:
			"00000023010000001100000007000000027674000000043466363400000005302e" +
				"322e300001871f",
	},
];

const HEX_DIGITS = "0123456789abcdef";

function hexOf(bytes: uint8[]): string {
	return bytes.map((b: uint8): string =>
		(b as uint32).toString(16).padStart(2, "0")
	).join("");
}

function bytesFrom(hex: string): uint8[] {
	const out: uint8[] = [];
	for (let i: int32 = 0; i < hex.length; i += 2) {
		const high = HEX_DIGITS.indexOf(hex[i]);
		out.push((high * 16 + HEX_DIGITS.indexOf(hex[i + 1])) as uint8);
	}
	return out;
}

function encoded(m: Message, version: uint32): string {
	const bytes = encode(m, version);
	return bytes.ok ? hexOf(bytes.value) : bytes.error.toString();
}

function reencoded(frame: string, version: uint32): string {
	const d = Decoder.create();
	d.version = version;
	const got = d.push(bytesFrom(frame));
	if (!got.ok) { return got.error.toString(); }
	if (got.value.length != 1) { return `${got.value.length} messages`; }
	return encoded(got.value[0], version);
}

function commandFrame(command: WorkspaceCommand, version: uint32): string {
	return encoded({ kind: MessageKind.Command, command: command }, version);
}

function reportedLayout(): Message {
	const m = withContext();
	if (m.kind != MessageKind.Layout) {
		throw new Error("withContext() is not a layout");
	}
	m.contexts[0].programs.push({
		id: "build",
		state: ProgramState.Blocked,
		need: ProgramNeed.Question,
		progress: 40,
		app: "make",
		title: "Build",
		message: "Which target?",
	});
	return m;
}

function layoutFrame(payload: string): string {
	const size = (payload.length / 2).toString(16).padStart(8, "0");
	return `${size}03${payload}`;
}

test "each message kind is these bytes on the wire, both ways" {
	const all = messages();
	assert all.length == MESSAGE_FRAMES.length;
	for (let i: int32 = 0; i < all.length; i++) {
		const frame = MESSAGE_FRAMES[i];
		const sent = encoded(all[i], PROTOCOL_VERSION);
		assert sent == frame, `${all[i].kind}: ${sent}`;
		const back = reencoded(frame, PROTOCOL_VERSION);
		assert back == frame, `${all[i].kind}: ${back}`;
	}
}

test "each workspace command is these bytes on the wire, both ways" {
	const all = commands();
	assert all.length == COMMAND_FRAMES.length;
	for (let i: int32 = 0; i < all.length; i++) {
		const frame = COMMAND_FRAMES[i];
		const sent = commandFrame(all[i], PROTOCOL_VERSION);
		assert sent == frame, `${all[i].kind}: ${sent}`;
		const back = reencoded(frame, PROTOCOL_VERSION);
		assert back == frame, `${all[i].kind}: ${back}`;
	}
}

test "each workspace event is these bytes on the wire, both ways" {
	const all = events();
	assert all.length == EVENT_FRAMES.length;
	for (let i: int32 = 0; i < all.length; i++) {
		const frame = EVENT_FRAMES[i];
		const m: Message = { kind: MessageKind.Event, event: all[i] };
		const sent = encoded(m, PROTOCOL_VERSION);
		assert sent == frame, `${all[i].kind}: ${sent}`;
		const back = reencoded(frame, PROTOCOL_VERSION);
		assert back == frame, `${all[i].kind}: ${back}`;
	}
}

test "a pane's context gains its fields at protocols 6, 9 and 10" {
	const m = reportedLayout();
	for (let v = OLDEST_PROTOCOL; v <= PROTOCOL_VERSION; v++) {
		let payload = LAYOUT_PAYLOAD;
		if (v >= 6) { payload += SEEN_TURNS_FIELDS; }
		if (v >= 9) { payload += AGENT_FIELD; }
		if (v >= 10) { payload += UPSTREAM_FIELDS; }
		const frame = layoutFrame(payload);
		assert encoded(m, v) == frame, `protocol ${v}: ${encoded(m, v)}`;
		assert reencoded(frame, v) == frame, `protocol ${v}`;
	}
}

test "a Welcome gains its build at protocol 11, its release at 15 and its login at 17" {
	for (const w of WELCOME_FRAMES) {
		const m = greet(w.version, 7, "vt", "4f64", "0.2.0", 100127);
		assert encoded(m, w.version) == w.frame, `${w.version}`;
		assert reencoded(w.frame, w.version) == w.frame, `${w.version}`;
	}
}

test "a split and a focus move to the oldest peer carry no later field" {
	assert commandFrame({
		kind: CommandKind.Split,
		pane: pane(5),
		axis: Axis.Stacked,
		before: false,
	}, OLDEST_PROTOCOL) == "0000000605060000000501";
	assert commandFrame({
		kind: CommandKind.FocusDirection,
		direction: Direction.Down,
		from: null,
	}, OLDEST_PROTOCOL) == "00000002050903";
}
