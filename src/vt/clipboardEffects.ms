import {
	GhosttyClipboardLocation,
	GhosttyClipboardRead,
	GhosttyClipboardReadReply,
	GhosttyClipboardReadResult,
	GhosttyClipboardWrite,
	GhosttyClipboardWriteReply,
	GhosttyClipboardWriteResult,
	GhosttyTerminal,
	size_t,
} from "../../vendor/ghostty/include/ghostty/vt.h";
import { encodeBase64 } from "std/crypto/encoding";
import { Effects, effectsAt } from "./effectState";
import { pushAll } from "./vtNative";
import { wellFormed } from "./wellFormed";

const PLAIN_TEXT = "text/plain";

@exportName("haroVtClipboardWrite")
function clipboardWrite(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	write: Ptr<GhosttyClipboardWrite>,
): void {
	let reply: GhosttyClipboardWriteReply = {
		size: sizeof GhosttyClipboardWriteReply as size_t,
		result:
			GhosttyClipboardWriteResult.GHOSTTY_CLIPBOARD_WRITE_RESULT_UNSUPPORTED,
	};
	const text = plainText(write);
	if (text !== null) {
		effectsAt(effects).clipboard = text;
		reply.result =
			GhosttyClipboardWriteResult.GHOSTTY_CLIPBOARD_WRITE_RESULT_SUCCESS;
	}
	write.reply(write, reply as Ptr<GhosttyClipboardWriteReply>);
}

function plainText(write: Ptr<GhosttyClipboardWrite>): string | null {
	const standard = GhosttyClipboardLocation.GHOSTTY_CLIPBOARD_LOCATION_STANDARD;
	if (write.location != standard) { return null; }
	if (write.contents_len == 0) { return ""; }
	for (const c of write.contents[0..write.contents_len]) {
		if (c.mime.ptr[0..c.mime.len].asString() == PLAIN_TEXT) {
			return wellFormed(c.data.ptr[0..c.data.len]);
		}
	}
	return null;
}

const OSC52_REPLY = "\x1b]52;";
const SHORTEST_OSC52_REPLY = "\x1b]52;c;\x07".byteLength;

// libghostty takes a read's reply before the callback returns, so the callback
// denies it and this moves the empty reply written after mark (ESC ] 52 ; c ;
// and the program's terminator) into readFrame, for answerClipboard to fill
// once the user decides.
@exportName("haroVtClipboardRead")
function clipboardRead(
	terminal: GhosttyTerminal,
	effects: Ptr<void>,
	read: Ptr<GhosttyClipboardRead>,
): void {
	let reply: GhosttyClipboardReadReply = {
		size: sizeof GhosttyClipboardReadReply as size_t,
		result: GhosttyClipboardReadResult.GHOSTTY_CLIPBOARD_READ_RESULT_DENIED,
	};
	const e = effectsAt(effects);
	const mark = e.replies.length;
	read.reply(read, reply as Ptr<GhosttyClipboardReadReply>);
	const standard = GhosttyClipboardLocation.GHOSTTY_CLIPBOARD_LOCATION_STANDARD;
	if (read.location == standard) { holdRead(e, mark); }
}

function holdRead(e: Effects, from: int32): void {
	if (e.readFrame !== null || e.replies.length - from < SHORTEST_OSC52_REPLY) {
		return;
	}
	const prefix = OSC52_REPLY.asBytes();
	for (let i = 0; i < prefix.length; i++) {
		if (e.replies[from + i] != prefix[i]) { return; }
	}
	let frame: Vec<uint8> = [];
	pushAll(frame, e.replies[from..e.replies.length]);
	e.replies.shrink(from);
	e.readFrame = frame;
	e.readAsked = true;
}

const SEMICOLON: uint8 = 0x3b;

export function answerRead(
	this e: Effects,
	text: string,
	allow: boolean,
): boolean {
	const frame = e.readFrame;
	if (frame === null) { return false; }
	let head = 0;
	let semicolons = 0;
	while (head < frame.length && semicolons < 2) {
		if (frame[head] == SEMICOLON) { semicolons++; }
		head++;
	}
	pushAll(e.replies, frame[0..head]);
	if (allow) { pushAll(e.replies, text.asBytes().encodeBase64().asBytes()); }
	pushAll(e.replies, frame[head..frame.length]);
	e.readFrame = null;
	return true;
}
