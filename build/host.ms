import { define } from "std/meta";

export const hostOs: string = @comptime { return define("os"); };
export const hostCpu: string = @comptime { return define("cpu"); };

export function platformOf(os: string, cpu: string): string {
	const arch = cpu == "aarch64" || cpu == "arm64" ? "arm64" : "x64";
	return `${os == "macos" ? "macos" : os == "windows" ? "windows" : "linux"}-${arch}`;
}

export const hostPlatform = platformOf(hostOs, hostCpu);
