when (!windows) {
	@include("unistd.h");

	extern function setsid(): int32;
}

export function leaveSession(): void {
	when (!windows) { const _session = setsid(); }
}
