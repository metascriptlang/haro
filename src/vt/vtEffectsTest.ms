import {
	ANCHOR_CAP,
	Rgb,
	Vt,
	VtError,
	anchorRow,
	answerClipboard,
	clipboardAsked,
	create,
	free,
	palette,
	lines,
	pwd,
	resize,
	scrollTop,
	setDefaultColors,
	setScrollback,
	takeClipboard,
	takeEvents,
	dropReplies,
	pendingReplies,
	title,
	update,
	write,
	writeText,
} from "./vt";
import { NOTIFICATION_BODY_BYTES, NOTIFICATION_TITLE_BYTES } from "./vtEffects";
import { ShellMark, ShellStep } from "./vtEvents";
import { pushAll } from "./vtNative";
import {
	ascii,
	linefeedLines,
	withVt,
	writeBroken,
} from "./vtRig";

test "a cursor position query is answered with the cursor's place" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("ab\x1b[6n");
		assert vt.pending() == "\x1b[1;3R";
	});
}

test "bells, a title and a pwd reach the host as events once each" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x07a\x07\x1b]2;build: ok\x07\x1b]7;file:///C:/Users/me\x07");
		const first = vt.takeEvents();
		assert first.bells == 2;
		assert first.titleChanged;
		assert first.pwdChanged;
		const title = vt.title();
		assert title.ok;
		if (title.ok) { assert title.value == "build: ok"; }
		const pwd = vt.pwd();
		assert pwd.ok;
		if (pwd.ok) { assert pwd.value == "file:///C:/Users/me"; }
		const second = vt.takeEvents();
		assert second.bells == 0;
		assert !second.titleChanged;
		assert !second.pwdChanged;
	});
}

test "a desktop notification reaches the host once, by OSC 9 with a body and OSC 777 with a title" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b]9;build done\x07");
		const nine = vt.takeEvents().notifications;
		assert nine.length == 1;
		assert nine[0].title == "";
		assert nine[0].body == "build done";
		vt.writeText("\x1b]777;notify;make;all green\x07");
		const rxvt = vt.takeEvents().notifications;
		assert rxvt.length == 1;
		assert rxvt[0].title == "make";
		assert rxvt[0].body == "all green";
		assert vt.takeEvents().notifications.length == 0;
	});
}

test "two notifications in one write both reach the host, in order" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b]9;first\x07\x1b]9;second\x07");
		const got = vt.takeEvents().notifications;
		assert got.length == 2;
		assert got[0].body == "first";
		assert got[1].body == "second";
	});
}

function stepsOf(marks: Vec<ShellMark>): string {
	return marks.map((m: ShellMark): string => {
		if (m.step === ShellStep.Prompt) { return "prompt"; }
		return `done ${m.done.exitCode ?? -1} ${m.done.command} ${m.done.durationMs !== null}`;
	}).join("|");
}

test "OSC 133 marks reach the host in order: a primary prompt, and a command done with its exit code" {
	assert withVt(40, 4, (vt: Vt): void => {
		vt.writeText("\x1b]133;A\x07$ \x1b]133;P;k=r\x07\x1b]133;B\x07");
		assert stepsOf(vt.takeEvents().shell) == "prompt";
		vt.writeText("make test\r\n\x1b]133;C;cmdline_url=make%20test\x07ok\r\n\x1b]1");
		assert stepsOf(vt.takeEvents().shell) == "";
		vt.writeText("33;D;3\x07\x1b]133;A\x07$ ");
		assert stepsOf(vt.takeEvents().shell) == "done 3 make test true|prompt";
		vt.writeText("\x1b]133;D\x07");
		assert stepsOf(vt.takeEvents().shell) == "done -1  false";
		assert vt.takeEvents().shell.length == 0;
	});
}

function promptAnchor(vt: Vt): int32 {
	for (const m of vt.takeEvents().shell) {
		if (m.step === ShellStep.Prompt) { return m.at; }
	}
	return -1;
}

function anchorText(vt: Vt, id: int32): string {
	const row = vt.anchorRow(id);
	if (!row.ok) { return "<failed>"; }
	const y = row.value;
	if (y === null) { return "<none>"; }
	vt.scrollTop();
	if (!vt.update().ok) { return "<update failed>"; }
	const shown = vt.lines();
	if (!shown.ok || y >= (shown.value.length as int32)) { return `${y}:<off screen>`; }
	return `${y}:${shown.value[y]}`;
}

test "an OSC 133 anchor stays on its prompt through 100 scrolled lines and a narrowing resize" {
	assert withVt(20, 8, (vt: Vt): void => {
		vt.writeText("aaaaaaaaaaaaaaa\r\nbbbbbbbbbbbbbbb\r\n\x1b]133;A\x07$ ls");
		const at = promptAnchor(vt);
		assert anchorText(vt, at) == "2:$ ls";
		vt.writeText(linefeedLines(100));
		assert anchorText(vt, at) == "2:$ ls";
		assert vt.resize(10, 8).ok;
		assert anchorText(vt, at) == "4:$ ls";
	});
}

test "a command's done mark carries anchors on its prompt, its output and the row after it" {
	assert withVt(20, 6, (vt: Vt): void => {
		vt.writeText("\x1b]133;A\x07$ make\r\n\x1b]133;C\x07ok\r\n\x1b]133;D;1\x07");
		const marks = vt.takeEvents().shell;
		assert marks.length == 2;
		const done = marks[1];
		assert done.step === ShellStep.CommandDone;
		if (done.step === ShellStep.CommandDone) {
			const prompt = done.done.prompt;
			const output = done.done.output;
			assert prompt !== null && output !== null;
			if (prompt !== null && output !== null) {
				assert anchorText(vt, prompt) == "0:$ make";
				assert anchorText(vt, output) == "1:ok";
			}
			assert anchorText(vt, done.done.end) == "2:";
		}
	});
}

test "an anchor whose row left scrollback has no value, and the table drops it and keeps its cap" {
	assert withVt(20, 4, (vt: Vt): void => {
		assert vt.setScrollback(10).ok;
		vt.writeText("\x1b]133;A\x07$ ");
		const pruned = promptAnchor(vt);
		vt.writeText(linefeedLines(5000));
		assert anchorText(vt, pruned) == "<none>";
		vt.writeText("\x1b]133;A\x07".repeat(ANCHOR_CAP + 10));
		const marks = vt.takeEvents().shell;
		assert vt.effects.anchors.length == ANCHOR_CAP;
		assert vt.effects.anchors[0].id != pruned;
		const first = marks[0];
		const last = marks[marks.length - 1];
		if (first.step === ShellStep.Prompt && last.step === ShellStep.Prompt) {
			assert anchorText(vt, first.at) == "<none>";
			assert anchorText(vt, last.at) != "<none>";
		}
	});
}

test "a notification's text stops at its cap on a character, and bytes that are not UTF-8 read as U+FFFD" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText(`\x1b]777;notify;${"t".repeat(300)};${"中".repeat(400)}\x07`);
		const long = vt.takeEvents().notifications;
		assert long.length == 1;
		assert long[0].title == "t".repeat(NOTIFICATION_TITLE_BYTES);
		assert long[0].body == "中".repeat(NOTIFICATION_BODY_BYTES / 3);
		let bytes: Vec<uint8> = [];
		pushAll(bytes, "\x1b]9;a".asBytes());
		for (const b of [0xff, 0x62, 0xe4, 0xb8, 0x63, 0xed, 0xa0, 0x80, 0x07]) { bytes.push(b as uint8); }
		vt.write(bytes);
		const broken = vt.takeEvents().notifications;
		assert broken.length == 1;
		assert broken[0].body == "a\u{fffd}b\u{fffd}\u{fffd}c\u{fffd}\u{fffd}\u{fffd}";
	});
}

function replyTo(query: string): string {
	const created = Vt.create(20, 4);
	if (!created.ok) { return "create failed"; }
	const vt = created.value;
	defer vt.free();
	vt.writeText(query);
	const replied = vt.pending();
	return replied;
}

test "the device attributes and the version name Haro as a VT220 with colour and clipboard" {
	assert replyTo("\x1b[c") == "\x1b[?62;22;52c";
	assert replyTo("\x1b[>c") == "\x1b[>1;10;0c";
	assert replyTo("\x1b[>q") == "\x1bP>|haro\x1b\\";
}

test "the tertiary device attributes carry a zero unit id" {
	assert replyTo("\x1b[=c") == "\x1bP!|00000000\x1b\\";
}

test "a mode report names a mode set, reset and unknown" {
	assert replyTo("\x1b[?2004$p") == "\x1b[?2004;2$y";
	assert replyTo("\x1b[?2004h\x1b[?2004$p") == "\x1b[?2004;1$y";
	assert replyTo("\x1b[?9999$p") == "\x1b[?9999;0$y";
}

test "colour queries answer with the host's defaults, a program's override and the palette" {
	assert replyTo("\x1b]11;?\x07") == "\x1b]11;rgb:0000/0000/0000\x07";
	assert replyTo("\x1b]10;?\x07") == "\x1b]10;rgb:ffff/ffff/ffff\x07";
	assert replyTo("\x1b]11;rgb:10/20/30\x07\x1b]11;?\x07") == "\x1b]11;rgb:1010/2020/3030\x07";
	assert replyTo("\x1b]4;1;?\x07") == "\x1b]4;1;rgb:cccc/6666/6666\x07";
}

test "a theme the host sets is what a colour query reports" {
	assert withVt(20, 4, (vt: Vt): void => {
		assert vt.setDefaultColors({ r: 0x28, g: 0x2c, b: 0x34 }, { r: 0xff, g: 0xff, b: 0xfe }).ok;
		vt.writeText("\x1b]11;?\x1b\\");
		assert vt.pending() == "\x1b]11;rgb:ffff/ffff/fefe\x1b\\";
	});
}

function cursorColorAfter(text: string): Result<Rgb | null, VtError> {
	const vt = try Vt.create(20, 4);
	defer vt.free();
	vt.writeText(text);
	const updated = vt.update();
	const colors = vt.palette();
	if (!updated.ok || !colors.ok) { return Result.err(VtError.ReadFailed); }
	return Result.ok(colors.value.cursor);
}

test "a program sets the cursor colour with OSC 12 and resets it with OSC 112" {
	const red: Rgb = { r: 255, g: 0, b: 0 };
	const fresh = cursorColorAfter("");
	assert fresh.ok && fresh.value === null;
	const set = cursorColorAfter("\x1b]12;#ff0000\x07");
	assert set.ok && set.value == red;
	const reset = cursorColorAfter("\x1b]12;#ff0000\x07\x1b]112\x07");
	assert reset.ok && reset.value === null;
}

test "an OSC 52 write reaches the host once, and only for the standard clipboard" {
	assert withVt(20, 4, (vt: Vt): void => {
		assert vt.takeClipboard() === null;
		vt.writeText("\x1b]52;p;cHJpbWFyeQ==\x07");
		assert vt.takeClipboard() === null;
		vt.writeText("\x1b]52;c;aGVsbG8gd29ybGQ=\x07");
		assert vt.takeClipboard() == "hello world";
		assert vt.takeClipboard() === null;
		vt.writeText("\x1b]52;c;\x07");
		assert vt.takeClipboard() == "";
	});
}

test "an OSC 52 write with invalid UTF-8 reaches the host as well-formed text" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeBroken("\x1b]52;c;YQ==\x07", "");
		assert vt.takeClipboard() == "a";
		vt.writeText("\x1b]52;c;YdJi\x07");
		const text = vt.takeClipboard();
		assert text !== null;
		if (text !== null) { assert text == "a\u{fffd}b"; }
	});
}

function pending(this vt: Vt): string {
	const text = ascii(vt.pendingReplies());
	vt.dropReplies();
	return text;
}

test "a size query is answered with the terminal's own cells and pixels, as is the report mode 2048 starts with" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b[18t");
		assert vt.pending() == "\x1b[8;4;20t";
		vt.writeText("\x1b[14t\x1b[16t");
		assert vt.pending() == "\x1b[4;0;0t\x1b[6;0;0t";
		vt.writeText("\x1b[?2048h");
		assert vt.pending() == "\x1b[48;4;20;0;0t";
	});
}

test "an OSC 52 read waits for the host and is answered in the frame the program used" {
	assert withVt(20, 4, (vt: Vt): void => {
		assert !vt.clipboardAsked();
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.pending() == "";
		assert vt.clipboardAsked();
		assert !vt.clipboardAsked();
		assert vt.answerClipboard("hello", true).ok;
		assert vt.pending() == "\x1b]52;c;aGVsbG8=\x1b\\";
		assert !vt.answerClipboard("again", true).ok;
		vt.writeText("\x1b]52;c;?\x07");
		assert vt.clipboardAsked();
		assert vt.answerClipboard("secret", false).ok;
		assert vt.pending() == "\x1b]52;c;\x07";
	});
}

test "base64 in an OSC 52 answer pads one and two leftover bytes" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.answerClipboard("ab", true).ok;
		assert vt.pending() == "\x1b]52;c;YWI=\x1b\\";
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.answerClipboard("a", true).ok;
		assert vt.pending() == "\x1b]52;c;YQ==\x1b\\";
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.answerClipboard("", true).ok;
		assert vt.pending() == "\x1b]52;c;\x1b\\";
	});
}

test "an OSC 5522 clipboard read is refused at once rather than waiting for an OSC 52 answer" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b]5522;type=read:id=r1;dGV4dC9wbGFpbg==\x1b\\");
		assert !vt.clipboardAsked();
		assert vt.pending() == "\x1b]5522;type=read:status=EPERM:id=r1\x1b\\";
	});
}

test "clipboard writes while a read waits leave the waiting answer intact" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.clipboardAsked();
		vt.writeText("\x1b]52;c;YQ==\x1b\\\x1b]52;c;Yg==\x1b\\");
		assert vt.answerClipboard("hello", true).ok;
		assert vt.pending() == "\x1b]52;c;aGVsbG8=\x1b\\";
	});
}

test "a second read while one waits, and a primary-selection read, get an empty answer at once" {
	assert withVt(20, 4, (vt: Vt): void => {
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.clipboardAsked();
		vt.writeText("\x1b]52;c;?\x1b\\");
		assert vt.pending() == "\x1b]52;c;\x1b\\";
		assert !vt.clipboardAsked();
		assert vt.answerClipboard("x", true).ok;
		assert vt.pending() == "\x1b]52;c;eA==\x1b\\";
		vt.writeText("\x1b]52;p;?\x1b\\");
		assert vt.pending() == "\x1b]52;p;\x1b\\";
		assert !vt.clipboardAsked();
	});
}
