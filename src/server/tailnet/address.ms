import { TailnetError, TailnetFault, failure } from "./identity";

function allOf(text: string, allowed: string): boolean {
	if (text == "") {
		return false;
	}
	for (let i = 0; i < text.length; i++) {
		if (!allowed.includes(text[i])) {
			return false;
		}
	}
	return true;
}

function decimal(text: string, maxDigits: int32): int32 | null {
	if (text.length > maxDigits || !allOf(text, "0123456789")) {
		return null;
	}
	if (text.length > 1 && text[0] == "0") {
		return null;
	}
	let value: int32 = 0;
	for (let i = 0; i < text.length; i++) {
		value = value * 10 + (text.charCodeAt(i) - 48) as int32;
	}
	return value;
}

function inTailnetIpv4(host: string): boolean {
	const parts = host.split(".");
	if (parts.length != 4) {
		return false;
	}
	for (const part of parts) {
		const octet = decimal(part, 3);
		if (octet === null || octet > 255) {
			return false;
		}
	}
	const second = decimal(parts[1], 3) ?? 0;
	return parts[0] == "100" && second >= 64 && second <= 127;
}

function inTailnetIpv6(host: string): boolean {
	const prefix = "fd7a:115c:a1e0:";
	const lower = host.toLowerCase();
	return (
		lower.startsWith(prefix) &&
		allOf(lower.slice(prefix.length), "0123456789abcdef:")
	);
}

export function tailnetHost(remote: string): Result<string, TailnetError> {
	const refused = failure(
		TailnetFault.NotTailnetAddress,
		`${remote} is not a tailnet address and port ` +
			"(100.64.0.0/10 or fd7a:115c:a1e0::/48)",
	);
	const bracketed = remote.startsWith("[");
	const close = bracketed ? remote.indexOf("]:") : remote.lastIndexOf(":");
	if (close < 0) {
		return Result.err(refused);
	}
	const host = bracketed ? remote.slice(1, close) : remote.slice(0, close);
	const port = decimal(remote.slice(close + (bracketed ? 2 : 1)), 5);
	if (port === null || port < 1 || port > 65535) {
		return Result.err(refused);
	}
	const inside = bracketed ? inTailnetIpv6(host) : inTailnetIpv4(host);
	return inside ? Result.ok(host) : Result.err(refused);
}
