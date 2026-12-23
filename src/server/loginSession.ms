// The macOS login a process was started in. A server outlives a logout, and from then on what it starts
// cannot reach the screen, the keychain or the clipboard of the next login: a window of that login
// replaces it, and new terminals go to a holder of the server's own login.
when (macos) {
	import { launchctlWithin } from "./launchd/launchctl";

	@include("bsm/audit.h");

	extern function getaudit_addr(info: Ptr<void>, size: int32): int32;

	const AUDIT_GRAPHIC_FLAG: uint32 = 0x10;
	const AUDIT_INFO_BYTES: int32 = 48;
	const AUDIT_SESSION_WORD: int32 = 9;
	const AUDIT_FLAGS_WORD: int32 = 10;
	const NO_AUDIT_SESSION: uint32 = 0xffffffff;
	const LOGIN_CHECK_MS: int32 = 1000;

	function auditInfo(): uint32[] | null {
		const info: uint32[] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
		const into = info as Span<uint32> as Ptr<void>;
		return getaudit_addr(into, AUDIT_INFO_BYTES) == 0 ? info : null;
	}

	export function loginSession(): uint32 {
		const session = auditInfo()?.[AUDIT_SESSION_WORD] ?? 0;
		return session == NO_AUDIT_SESSION ? 0 : session;
	}

	export function graphicLogin(): uint32 {
		const info = auditInfo();
		if (info === null) { return 0; }
		const graphic = (info[AUDIT_FLAGS_WORD] & AUDIT_GRAPHIC_FLAG) != 0;
		return graphic ? loginSession() : 0;
	}

	// The graphic flag outlives the login's window server.
	export async function loginLives(session: uint32): Promise<boolean> {
		const asked = await launchctlWithin(
			["print", `login/${session}`],
			LOGIN_CHECK_MS,
		);
		return asked.ok;
	}
} else {
	export function loginSession(): uint32 { return 0; }
	export function graphicLogin(): uint32 { return 0; }
	export async function loginLives(session: uint32): Promise<boolean> {
		return true;
	}
}

// 0 is a login nobody could name, which never replaces nor refuses anything.
export function anotherLogin(a: uint32, b: uint32): boolean {
	return a != 0 && b != 0 && a != b;
}

test "only two logins that are both known differ" {
	assert anotherLogin(100127, 100005);
	assert !anotherLogin(100127, 100127);
	assert !anotherLogin(0, 100005) && !anotherLogin(100127, 0) && !anotherLogin(0, 0);
}
