import { env, envPairs } from "std/process";
import { append } from "../../pty/bytes";

type Errno = int32;

export struct Limit {
	resource: int32;
	soft: uint64;
	hard: uint64;
}

export struct Inherited {
	args: string[];
	env: string[];
	limits: Limit[];
}

export function framed(payload: Readonly<Span<uint8>>): uint8[] {
	const n = payload.length as uint32;
	const out: uint8[] = [
		(n & 0xff) as uint8,
		((n >> 8) & 0xff) as uint8,
		((n >> 16) & 0xff) as uint8,
		((n >> 24) & 0xff) as uint8,
	];
	out.append(payload);
	return out;
}

export function unframed(bytes: uint8[]): uint8[] | null {
	if (bytes.length < 4) { return null; }
	const n =
		(bytes[0] as int32) |
		((bytes[1] as int32) << 8) |
		((bytes[2] as int32) << 16) |
		((bytes[3] as int32) << 24);
	if (bytes.length < 4 + n) { return null; }
	return bytes.slice(4, 4 + n);
}

when (macos) {
	import { DETACH_ENV } from "./job";

	@include("errno.h");
	@include("sys/resource.h");

	extern function getrlimit(resource: int32, limit: Ptr<void>): int32;
	extern function setrlimit(resource: int32, limit: Ptr<void>): int32;
	extern const errno: Errno from "errno";
	extern const EINVAL: int32 from "EINVAL";

	export const DIRECT_ENV = "HARO_LAUNCHD_DIRECT";

	function limitsOf(resource: int32): Result<Limit, Errno> {
		const slot: uint64[] = [0, 0];
		if (getrlimit(resource, slot as Span<uint64> as Ptr<void>) != 0) {
			return Result.err(errno);
		}
		return Result.ok({ resource: resource, soft: slot[0], hard: slot[1] });
	}

	function everyLimit(): Result<Limit[], string> {
		const limits: Limit[] = [];
		for (let resource: int32 = 0; ; resource++) {
			const limit = limitsOf(resource);
			if (limit.ok) {
				limits.push(limit.value);
			} else if (limit.error == EINVAL) {
				return Result.ok(limits);
			} else {
				return Result.err(
					`getrlimit ${resource} failed (errno ${limit.error})`,
				);
			}
		}
	}

	export function capture(args: string[]): Result<Inherited, string> {
		const pairs = envPairs();
		pairs.delete(DETACH_ENV);
		pairs.delete(DIRECT_ENV);
		pairs.delete("XPC_FLAGS");
		pairs.set("XPC_SERVICE_NAME", "0");
		const vars: string[] = [];
		for (const [k, v] of pairs) { vars.push(`${k}=${v}`); }
		return Result.ok({ args: args, env: vars, limits: try everyLimit() });
	}

	function same(a: Limit, b: Limit): boolean {
		return a.soft == b.soft && a.hard == b.hard;
	}

	function restoreLimit(wanted: Limit): Result<void, string> {
		const current = limitsOf(wanted.resource);
		if (!current.ok) {
			return Result.err(
				`getrlimit ${wanted.resource} failed (errno ${current.error})`,
			);
		}
		if (same(current.value, wanted)) { return Result.ok(null); }
		const slot: uint64[] = [wanted.soft, wanted.hard];
		const given = slot as Span<uint64> as Ptr<void>;
		if (setrlimit(wanted.resource, given) != 0) {
			return Result.err(
				`cannot restore resource limit ${wanted.resource} (errno ${errno})`,
			);
		}
		const now = limitsOf(wanted.resource);
		if (!now.ok || !same(now.value, wanted)) {
			return Result.err(
				`resource limit ${wanted.resource} was clamped instead of inherited`,
			);
		}
		return Result.ok(null);
	}

	export function restore(inherited: Inherited): Result<void, string> {
		for (const limit of inherited.limits) { try restoreLimit(limit); }
		for (const [k, _v] of envPairs()) { const _gone = env.delete(k); }
		for (const entry of inherited.env) {
			const eq = entry.indexOf("=", 1);
			if (eq > 0) {
				const _set = env.set(entry.slice(0, eq), entry.slice(eq + 1));
			}
		}
		return Result.ok(null);
	}
}

test "inherited state crosses the handshake framed" {
	const payload = JSON.stringify({
		args: ["run", "--detach"],
		env: ["A=1"],
		limits: [
			{ resource: 8, soft: 256 as uint64, hard: 9223372036854775807 as uint64 },
		],
	} as Inherited).asBytes();
	const bytes = framed(payload);
	assert unframed(bytes.slice(0, 3)) === null &&
		unframed(bytes.slice(0, bytes.length - 1)) === null;
	const back = JSON.parse<Inherited>((unframed(bytes) as uint8[]).asString());
	assert back.ok &&
		back.value.args.join(" ") == "run --detach" &&
		back.value.limits[0].hard == 9223372036854775807 as uint64;
}

test "the handshake frame is a little-endian u32 length, then its bytes" {
	assert framed([104, 105]).join(" ") == "2 0 0 0 104 105";
	const long = framed("x".repeat(0x010203).asBytes());
	assert long.slice(0, 4).join(" ") == "3 2 1 0";
	assert unframed([2, 0, 0, 0, 104, 105, 9])?.join(" ") == "104 105";
}
