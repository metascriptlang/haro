export struct UrlRange {
	from: int32;
	to: int32;
}

const SCHEMES: Readonly<string[]> = [
	"https://", "http://", "mailto:", "ftp://", "file:", "ssh:", "git://", "tel:", "magnet:",
	"ipfs://", "ipns://", "gemini://", "gopher://", "news:",
];

const URL_PUNCTUATION = "-.~:/?#@!$&*+,;=%";
const NON_WORD_RANGES: Readonly<int32[]> = [0xA0, 0xA0, 0x2000, 0x206F, 0x3000, 0x303F];

function isDigit(c: int32): boolean {
	return c >= "0".code && c <= "9".code;
}

function isWord(c: int32): boolean {
	if (c >= 0x80) {
		for (let i = 0; i < NON_WORD_RANGES.length; i += 2) {
			if (c >= NON_WORD_RANGES[i] && c <= NON_WORD_RANGES[i + 1]) {
				return false;
			}
		}
		return true;
	}
	return isDigit(c) || (c >= "A".code && c <= "Z".code) ||
		(c >= "a".code && c <= "z".code) || c == "_".code;
}

function isUrlChar(c: int32): boolean {
	return isWord(c) ||
		(c < 0x80 && URL_PUNCTUATION.indexOf(String.fromCharCode(c)) >= 0);
}

function isHex(c: int32): boolean {
	return isDigit(c) || (c >= "A".code && c <= "F".code) ||
		(c >= "a".code && c <= "f".code);
}

const PAST_END = -1;

function unitAt(text: string, i: int32): int32 {
	return i < text.length ? text.charCodeAt(i) as int32 : PAST_END;
}

function ipv6End(text: string, from: int32): int32 | null {
	if (unitAt(text, from) != "[".code) { return null; }
	let i = from + 1;
	while (isHex(unitAt(text, i)) || unitAt(text, i) == ":".code) { i++; }
	if (i == from + 1 || unitAt(text, i) != "]".code) { return null; }
	i++;
	if (unitAt(text, i) != ":".code) { return i; }
	let port = i + 1;
	while (isDigit(unitAt(text, port))) { port++; }
	return port > i + 1 ? port : i;
}

function charsEnd(text: string, from: int32): int32 {
	let i = from;
	while (isUrlChar(unitAt(text, i))) { i++; }
	return i;
}

function bracketedEnd(text: string, from: int32): int32 {
	const open = unitAt(text, from);
	if (open != "(".code && open != "[".code) { return from; }
	let i = from + 1;
	while (isWord(unitAt(text, i))) { i++; }
	const close = unitAt(text, i);
	return close == ")".code || close == "]".code ? i + 1 : from;
}

function schemeAt(text: string, i: int32): int32 {
	for (const scheme of SCHEMES) {
		const starts = text.charCodeAt(i) == scheme.charCodeAt(0);
		if (starts && text.slice(i, i + scheme.length) == scheme) {
			return scheme.length as int32;
		}
	}
	return 0;
}

function endsSentence(c: int32): boolean {
	return c == ",".code || c == ".".code;
}

function urlEnd(text: string, bodyFrom: int32): int32 | null {
	let end = bodyFrom;
	while (true) {
		const v6 = ipv6End(text, end);
		if (v6 !== null) {
			end = v6;
			continue;
		}
		const run = charsEnd(text, end);
		if (run == end) { break; }
		end = bracketedEnd(text, run);
	}
	while (end > bodyFrom && endsSentence(unitAt(text, end - 1))) { end--; }
	return end > bodyFrom ? end : null;
}

export function urlSpans(text: string): Vec<UrlRange> {
	let spans: Vec<UrlRange> = [];
	let i = 0;
	while (i < text.length) {
		const scheme = schemeAt(text, i);
		const end = scheme > 0 ? urlEnd(text, i + scheme) : null;
		if (end === null) {
			i++;
			continue;
		}
		spans.push({ from: i, to: end });
		i = end;
	}
	return spans;
}

export function urlAt(text: string, at: int32): UrlRange | null {
	for (const span of urlSpans(text)) {
		if (at >= span.from && at < span.to) { return span; }
	}
	return null;
}
