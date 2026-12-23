import { join } from "std/fs/path";
import { homeDir } from "std/os";

export const BIN_SUBDIR = "bin";
export const BIN_ENTRY = "haro-server";
export const BUNDLE_SUBPATH = "Haro Server.app";
export const BUNDLE_EXECUTABLE = "Contents/MacOS/haro-server";
export const BUNDLED_SERVER = `${BUNDLE_SUBPATH}/${BUNDLE_EXECUTABLE}`;

export function serverPath(): string {
	return `.haro/${BIN_SUBDIR}/${BIN_ENTRY}`;
}

// The server's file on this machine; the one on a remote host is a Unix program.
export function localEntry(): string {
	when (windows) {
		return `${BIN_ENTRY}.exe`;
	} else {
		return BIN_ENTRY;
	}
}

export function localServerPath(): string {
	return join(join(join(homeDir(), ".haro"), BIN_SUBDIR), localEntry());
}
