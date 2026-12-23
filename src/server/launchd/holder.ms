when (macos) {
	import { realpath } from "std/fs";
	import { env, execPath } from "std/process";
	import { BUNDLED_SERVER } from "../paths";
	import { execDisclaimed } from "./exec";
	import { graphicLogin, loginLives } from "../loginSession";

	@include("dlfcn.h");
	@include("unistd.h");

	extern function getpid(): int32;
	extern function dlopen(path: cstring, mode: int32): Ptr<void> | null;
	extern function dlsym(handle: Ptr<void>, name: cstring): Ptr<void> | null;
	extern const RTLD_LAZY: int32 from "RTLD_LAZY";
	extern const RTLD_GLOBAL: int32 from "RTLD_GLOBAL";

	type ObjcClass = CFunction<(name: cstring) => Ptr<void> | null>;
	type ObjcSelector = CFunction<(name: cstring) => Ptr<void> | null>;
	type ObjcSend = CFunction<(
		target: Ptr<void> | null,
		selector: Ptr<void> | null,
	) => Ptr<void> | null>;
	type ObjcSendLong = CFunction<(
		target: Ptr<void> | null,
		selector: Ptr<void> | null,
		value: int64,
	) => int8>;

	const APPKIT = "/System/Library/Frameworks/AppKit.framework/AppKit";
	const RESPONSIBLE_ENV = "_HARO_RESPONSIBLE_PID";
	const ACCESSORY_POLICY: int64 = 1;

	function inBundle(exe: string): boolean {
		return exe.endsWith(`/${BUNDLED_SERVER}`);
	}

	function bundledExe(): string {
		const real = realpath(execPath);
		return inBundle(real) ? real : execPath;
	}

	// A holder makes itself the responsible process for privacy prompts, instead
	// of the app or terminal that started it, by re-executing once with the
	// disclaim attribute.
	export function holderDisclaim(args: string[]): string | null {
		const marked = env.get(RESPONSIBLE_ENV) == `${getpid()}`;
		const _gone = env.delete(RESPONSIBLE_ENV);
		if (marked) { return null; }
		const _set = env.set(RESPONSIBLE_ENV, `${getpid()}`);
		const failed = execDisclaimed([bundledExe(), ...args]);
		return `cannot disclaim holder responsibility (${failed})`;
	}

	function registeredAsAccessory(): Result<void, string> {
		const framework = dlopen(APPKIT, RTLD_LAZY | RTLD_GLOBAL);
		if (framework === null) { return Result.err("cannot load AppKit"); }
		const classPtr = dlsym(framework, "objc_getClass");
		const selectorPtr = dlsym(framework, "sel_registerName");
		const sendPtr = dlsym(framework, "objc_msgSend");
		if (classPtr === null || selectorPtr === null || sendPtr === null) {
			return Result.err("AppKit Objective-C runtime unavailable");
		}
		const cls = classPtr as ObjcClass;
		const sel = selectorPtr as ObjcSelector;
		const send = sendPtr as ObjcSend;
		const sendLong = sendPtr as ObjcSendLong;
		const pool = send(cls("NSAutoreleasePool"), sel("new"));
		const app = send(cls("NSApplication"), sel("sharedApplication"));
		const policy = sel("setActivationPolicy:");
		const _policy = sendLong(app, policy, ACCESSORY_POLICY);
		const _launched = send(app, sel("finishLaunching"));
		const _drained = send(pool, sel("drain"));
		if (app === null) {
			return Result.err(
				"cannot register holder as an accessory application",
			);
		}
		return Result.ok(null);
	}

	// A holder registers as an accessory application, so its coalition stays
	// represented after GUI programs started in its terminals quit.
	export async function holderCheckIn(): Promise<Result<void, string>> {
		if (!inBundle(bundledExe())) { return Result.ok(null); }
		const login = graphicLogin();
		if (login == 0) { return Result.ok(null); }
		if (!(await loginLives(login))) {
			return Result.err(
				"GUI login unavailable; retaining headless holder startup",
			);
		}
		return registeredAsAccessory();
	}
}
