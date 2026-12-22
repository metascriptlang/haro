import { homeDir } from "std/os";
when (!macos) {
	import { env } from "std/process";
}

export function configPath(): string {
	return `${homeDir().replaceAll("\\", "/")}/.config/haro/config.ms`;
}

function windowsCacheDir(localAppData: string, home: string): string {
	const base = localAppData != "" ? localAppData : `${home}/AppData/Local`;
	return `${base.replaceAll("\\", "/")}/haro`;
}

export function cacheDir(): string {
	when (windows) {
		return windowsCacheDir(env.get("LOCALAPPDATA"), homeDir().replaceAll("\\", "/"));
	} else when (macos) {
		return `${homeDir()}/Library/Caches/haro`;
	} else {
		const xdg = env.get("XDG_CACHE_HOME");
		return `${xdg != "" ? xdg : `${homeDir()}/.cache`}/haro`;
	}
}

test "Windows keeps its cache under the home directory when LOCALAPPDATA is unset" {
	assert windowsCacheDir("C:\\Users\\me\\AppData\\Local", "C:/Users/me") ==
		"C:/Users/me/AppData/Local/haro";
	assert windowsCacheDir("", "C:/Users/me") == "C:/Users/me/AppData/Local/haro";
}
